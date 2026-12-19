"""Read-only GitHub stable release resolution and authoritative tag checks (nix-dsm.4).

Fetches GitHub Release objects and authoritative git refs over trusted
``https://api.github.com`` endpoints behind a single-hop injectable HTTP
transport. Never writes to source files, never executes shell commands, and
never logs authentication tokens.
"""

from __future__ import annotations

import email.utils
import http.client
import json
import math
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from typing import Any, Protocol

from .annotations import (
    CompiledVersionRegex,
    ParsedSemVer,
    compile_version_regex,
    parse_strict_stable_semver,
)
from .models import (
    SAFE_REF_RE,
    AnnotationKind,
    ErrorCode,
    InputClassification,
    InputRecord,
    InventoryReport,
    PlanError,
    PlanStatus,
    ReleaseCandidate,
    validate_inventory,
)

GITHUB_API_ORIGIN = "https://api.github.com"
GITHUB_API_HOST = "api.github.com"
GITHUB_API_VERSION = "2022-11-28"
USER_AGENT = "nix-config-flake-release-updater/1.0"

PER_PAGE = 100
MAX_PAGES_PER_REPO = 10
DEFAULT_TIMEOUT_SECONDS = 15.0
DEFAULT_MAX_RETRIES = 2
DEFAULT_MAX_REQUESTS_PER_RUN = 200
MAX_RESPONSE_BYTES = 10 * 1024 * 1024  # 10 MiB
MAX_REDIRECTS = 3

REPO_SEGMENT_RE = re.compile(r"^[A-Za-z0-9_.-]+$")
NUMERIC_REPO_RELEASES_RE = re.compile(r"^/repositories/[0-9]+/releases$")
AUTH_HEADER_LEAK_RE = re.compile(r"(?i)\b(?:bearer|token)\s+\S+")
CONTROL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")

_ALLOWED_PAGINATION_QUERY_KEYS = frozenset(
    {"page", "per_page", "after", "before", "since"}
)
_UNSET: Any = object()

_NON_CANDIDATE_STATUS_MAP: dict[InputClassification, tuple[PlanStatus, str]] = {
    InputClassification.SKIPPED_BY_ANNOTATION: (
        PlanStatus.SKIPPED_BY_ANNOTATION,
        "skipped by # nix-update: skip annotation",
    ),
    InputClassification.NO_REF: (
        PlanStatus.NO_REF,
        "GitHub input has no explicit ref; managed by ordinary nix flake update",
    ),
    InputClassification.COMMIT_PIN: (
        PlanStatus.COMMIT_PIN,
        "input is pinned to a 40-hex commit SHA",
    ),
    InputClassification.BRANCH_OR_NON_SEMVER: (
        PlanStatus.BRANCH_OR_NON_SEMVER,
        "ref is a branch or non-SemVer tag without version-regex annotation",
    ),
    InputClassification.UNSUPPORTED_URL_FORM: (
        PlanStatus.UNSUPPORTED_URL_FORM,
        "unsupported or non-GitHub URL form",
    ),
    InputClassification.DYNAMIC_URL: (
        PlanStatus.DYNAMIC_URL,
        "dynamic or interpolated URL expression",
    ),
}


@dataclass(frozen=True)
class HttpResponse:
    """Normalized single-hop HTTP response returned by an ``HttpTransport``."""

    status: int
    headers: Mapping[str, str] | Sequence[tuple[str, str]]
    body: bytes
    url: str

    def get_headers(self, name: str) -> list[str]:
        target = name.lower()
        if isinstance(self.headers, Mapping):
            return [v for k, v in self.headers.items() if k.lower() == target]
        return [v for k, v in self.headers if k.lower() == target]

    def get_header(self, name: str) -> str | None:
        values = self.get_headers(name)
        return values[0] if values else None


class TransportError(Exception):
    """Raised by an ``HttpTransport`` on network, timeout, protocol, or size errors."""

    def __init__(self, message: str, *, retryable: bool = True) -> None:
        super().__init__(message)
        self.retryable = retryable


class HttpTransport(Protocol):
    """Injectable single-hop read-only HTTP transport interface.

    Implementations MUST NOT follow HTTP redirects automatically; they must
    return 3xx responses directly so the resolver can validate every hop and
    account for every wire request against the per-run budget.
    """

    def get(
        self,
        url: str,
        headers: Mapping[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse: ...


@dataclass(frozen=True)
class ResolutionResult:
    """Deterministic per-input resolution outcome for downstream planning."""

    input_name: str
    status: PlanStatus
    reason: str
    current_ref: str | None = None
    target_ref: str | None = None
    selected_candidate: ReleaseCandidate | None = None
    error: PlanError | None = None


@dataclass(frozen=True)
class _ValidatedRelease:
    """Compact validated release metadata retained in the per-run cache."""

    tag_name: str
    draft: bool
    prerelease: bool
    release_id: int | None
    html_url: str | None
    published_at: str | None


@dataclass(frozen=True)
class _RefCheckOutcome:
    is_tag: bool
    is_branch: bool


@dataclass(frozen=True)
class _CachedFailure:
    """Immutable sanitized failure descriptor (never caches exception/traceback)."""

    message: str


@dataclass
class _RunContext:
    """Per-run request budget and caches."""

    request_count: int = 0
    releases_cache: dict[tuple[str, str], list[_ValidatedRelease] | _CachedFailure] = (
        field(default_factory=dict)
    )
    ref_cache: dict[tuple[str, str, str], _RefCheckOutcome | _CachedFailure] = field(
        default_factory=dict
    )


def _validate_token(token: str) -> str:
    """Validate a bearer token contains only printable non-whitespace ASCII."""
    if not token or any(ord(ch) < 0x21 or ord(ch) > 0x7E for ch in token):
        raise ValueError("invalid GitHub authentication token format")
    return token


def resolve_github_token(env: Mapping[str, str] | None = None) -> str | None:
    """Return optional validated GitHub token from ``GITHUB_TOKEN`` or ``GH_TOKEN``."""
    source = os.environ if env is None else env
    for key in ("GITHUB_TOKEN", "GH_TOKEN"):
        value = source.get(key)
        if value is not None:
            stripped = value.strip()
            if stripped:
                return _validate_token(stripped)
    return None


def redact_secrets(text: str, token: str | None = None) -> str:
    """Redact authentication tokens, Authorization credentials, and control chars."""
    redacted = text
    if token:
        redacted = redacted.replace(token, "[REDACTED]")
    redacted = AUTH_HEADER_LEAK_RE.sub("Bearer [REDACTED]", redacted)
    redacted = CONTROL_CHARS_RE.sub(" ", redacted)
    return redacted


def _validate_repo_segment(segment: str, label: str) -> str:
    if not segment or segment in (".", "..") or not REPO_SEGMENT_RE.fullmatch(segment):
        raise ValueError(f"invalid GitHub {label}: {segment!r}")
    return urllib.parse.quote(segment, safe="")


def _validate_ref_segment(ref: str) -> str:
    if not ref or ref in (".", "..") or not SAFE_REF_RE.fullmatch(ref):
        raise ValueError(f"invalid GitHub ref: {ref!r}")
    return urllib.parse.quote(ref, safe="")


def _parse_and_validate_origin(url: str) -> urllib.parse.SplitResult:
    try:
        parsed = urllib.parse.urlsplit(url)
        port = parsed.port
    except ValueError:
        raise TransportError("malformed API URL", retryable=False) from None

    if parsed.scheme != "https":
        raise TransportError(
            f"untrusted URL scheme {parsed.scheme!r}; only https is allowed",
            retryable=False,
        )
    if parsed.username is not None or parsed.password is not None:
        raise TransportError("credentials in URL are not allowed", retryable=False)
    if (parsed.hostname or "").lower() != GITHUB_API_HOST:
        raise TransportError(
            f"untrusted API host {parsed.hostname!r}; expected {GITHUB_API_HOST!r}",
            retryable=False,
        )
    if port not in (None, 443):
        raise TransportError(
            f"untrusted API port {port!r}; expected 443",
            retryable=False,
        )
    if parsed.fragment:
        raise TransportError("URL fragments are not allowed", retryable=False)
    return parsed


def _canonicalize_endpoint_url(
    url: str,
    *,
    enc_owner: str,
    enc_repo: str,
    endpoint_kind: str,
    enc_ref: str | None = None,
    allow_numeric_repo_pagination: bool = False,
) -> str:
    """Validate exact origin + endpoint identity and return canonical URL."""
    parsed = _parse_and_validate_origin(url)
    path = parsed.path
    if "//" in path or "/./" in path or "/../" in path or path.endswith(("/.", "/..")):
        raise TransportError("ambiguous path segments in API URL", retryable=False)

    segments = path.split("/")
    if endpoint_kind == "releases":
        if (
            len(segments) == 5
            and segments[0] == ""
            and segments[1] == "repos"
            and segments[2].lower() == enc_owner.lower()
            and segments[3].lower() == enc_repo.lower()
            and segments[4] == "releases"
        ):
            return url
        if allow_numeric_repo_pagination and NUMERIC_REPO_RELEASES_RE.fullmatch(path):
            # Reconstruct pagination query on the verified /repos/{owner}/{repo}/releases path.
            query_pairs = urllib.parse.parse_qsl(parsed.query, keep_blank_values=False)
            filtered = [
                (k, v) for k, v in query_pairs if k in _ALLOWED_PAGINATION_QUERY_KEYS
            ]
            rebuilt_query = urllib.parse.urlencode(filtered)
            canonical_path = f"/repos/{enc_owner}/{enc_repo}/releases"
            return (
                f"{GITHUB_API_ORIGIN}{canonical_path}?{rebuilt_query}"
                if rebuilt_query
                else f"{GITHUB_API_ORIGIN}{canonical_path}"
            )
    elif endpoint_kind in ("tags", "heads") and enc_ref is not None:
        if (
            len(segments) == 8
            and segments[0] == ""
            and segments[1] == "repos"
            and segments[2].lower() == enc_owner.lower()
            and segments[3].lower() == enc_repo.lower()
            and segments[4] == "git"
            and segments[5] == "matching-refs"
            and segments[6] == endpoint_kind
            and segments[7] == enc_ref
        ):
            return url

    raise TransportError(
        f"API URL path {path!r} does not match expected {endpoint_kind} endpoint "
        "(repository may have moved)",
        retryable=False,
    )


def _split_link_items(header_value: str) -> list[str]:
    """Split an RFC 5988 Link header on commas outside `<...>` and `"..."`."""
    items: list[str] = []
    current: list[str] = []
    in_angle = False
    in_quote = False
    escaped = False

    for ch in header_value:
        if in_quote:
            current.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_quote = False
            continue

        if in_angle:
            current.append(ch)
            if ch == ">":
                in_angle = False
            continue

        if ch == "<":
            in_angle = True
            current.append(ch)
        elif ch == '"':
            in_quote = True
            current.append(ch)
        elif ch == ",":
            part = "".join(current).strip()
            if part:
                items.append(part)
            current = []
        else:
            current.append(ch)

    if in_angle or in_quote:
        raise ValueError("unterminated Link header target or quoted parameter")

    tail = "".join(current).strip()
    if tail:
        items.append(tail)
    return items


def _extract_next_link(link_headers: Sequence[str]) -> str | None:
    """Parse all Link headers per RFC 5988 and return the unique ``next`` target URL."""
    next_urls: list[str] = []
    for raw_header in link_headers:
        if not raw_header or not raw_header.strip():
            continue
        for item in _split_link_items(raw_header):
            if not item.startswith("<"):
                raise ValueError("malformed Link header entry")
            end_angle = item.find(">")
            if end_angle == -1:
                raise ValueError("malformed Link header target")
            target = item[1:end_angle].strip()
            params_str = item[end_angle + 1 :].strip()
            if not target:
                raise ValueError("empty Link header target")

            # Parse `; key=value` parameters while respecting quoted strings.
            rels: list[str] = []
            idx = 0
            n = len(params_str)
            while idx < n:
                while idx < n and params_str[idx] in " \t":
                    idx += 1
                if idx >= n:
                    break
                if params_str[idx] != ";":
                    raise ValueError("malformed Link header parameter separator")
                idx += 1
                while idx < n and params_str[idx] in " \t":
                    idx += 1
                eq = params_str.find("=", idx)
                if eq == -1:
                    raise ValueError("malformed Link header parameter")
                key = params_str[idx:eq].strip().lower()
                idx = eq + 1
                while idx < n and params_str[idx] in " \t":
                    idx += 1
                if idx < n and params_str[idx] == '"':
                    idx += 1
                    val_chars: list[str] = []
                    esc = False
                    closed = False
                    while idx < n:
                        c = params_str[idx]
                        idx += 1
                        if esc:
                            val_chars.append(c)
                            esc = False
                        elif c == "\\":
                            esc = True
                        elif c == '"':
                            closed = True
                            break
                        else:
                            val_chars.append(c)
                    if not closed:
                        raise ValueError("unterminated quoted Link parameter")
                    val = "".join(val_chars)
                else:
                    semi = params_str.find(";", idx)
                    if semi == -1:
                        val = params_str[idx:].strip()
                        idx = n
                    else:
                        val = params_str[idx:semi].strip()
                        idx = semi
                if key == "rel":
                    rels.extend(token.lower() for token in val.split() if token)

            if "next" in rels:
                next_urls.append(target)

    if not next_urls:
        return None
    if len(set(next_urls)) > 1:
        raise ValueError("conflicting Link rel=next targets")
    return next_urls[0]


def _sanitize_rate_limit_reset(raw: str | None) -> str | None:
    if not raw:
        return None
    stripped = raw.strip()
    if stripped.isdigit():
        return stripped
    return None


def _sanitize_retry_after(raw: str | None) -> str | None:
    if not raw:
        return None
    stripped = raw.strip()
    if stripped.isdigit():
        return stripped
    try:
        parsed_dt = email.utils.parsedate_to_datetime(stripped)
        if parsed_dt is not None:
            return stripped if not CONTROL_CHARS_RE.search(stripped) else None
    except (TypeError, ValueError):
        return None
    return None


def _reject_json_constant(token: str) -> Any:
    raise ValueError(f"non-standard JSON constant {token!r} is not allowed")


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Disable automatic urllib redirects so the resolver owns every hop."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):  # type: ignore[override]
        return None


class UrllibTransport:
    """Single-hop read-only stdlib HTTP transport with bounded reads and framing checks."""

    def __init__(self, opener: urllib.request.OpenerDirector | None = None) -> None:
        self._opener = (
            opener
            if opener is not None
            else urllib.request.build_opener(_NoRedirectHandler())
        )

    def get(
        self,
        url: str,
        headers: Mapping[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse:
        _parse_and_validate_origin(url)
        try:
            req = urllib.request.Request(url, headers=dict(headers), method="GET")
            with self._opener.open(req, timeout=timeout) as resp:
                body = resp.read(max_bytes + 1)
                if len(body) > max_bytes:
                    raise TransportError(
                        f"response exceeded maximum size of {max_bytes} bytes",
                        retryable=False,
                    )
                resp_headers = list(resp.headers.items())
                # Verify Content-Length framing on uncompressed responses.
                content_length_raw = resp.headers.get("Content-Length")
                content_encoding = resp.headers.get("Content-Encoding")
                if (
                    content_length_raw is not None
                    and not content_encoding
                    and content_length_raw.strip().isdigit()
                ):
                    expected_len = int(content_length_raw.strip())
                    if len(body) < expected_len:
                        raise TransportError(
                            "incomplete HTTP response body (shorter than Content-Length)",
                            retryable=True,
                        )
                return HttpResponse(
                    status=resp.status,
                    headers=resp_headers,
                    body=body,
                    url=url,
                )
        except urllib.error.HTTPError as exc:
            status = exc.code
            resp_headers = list(exc.headers.items()) if exc.headers else []
            try:
                exc.close()
            except Exception:
                pass
            return HttpResponse(
                status=status,
                headers=resp_headers,
                body=b"",
                url=url,
            )
        except TransportError:
            raise
        except TimeoutError:
            raise TransportError("request timed out", retryable=True) from None
        except http.client.HTTPException:
            raise TransportError(
                "HTTP protocol error while reading response", retryable=True
            ) from None
        except urllib.error.URLError as exc:
            raise TransportError(
                f"network error: {exc.reason}", retryable=True
            ) from None
        except OSError:
            raise TransportError("I/O network error", retryable=True) from None
        except ValueError:
            raise TransportError(
                "invalid HTTP request parameters", retryable=False
            ) from None


class _ApiFailure(Exception):
    """Internal classified API failure carrying a redacted message."""

    def __init__(self, message: str) -> None:
        super().__init__(message)
        self.message = message


def _validate_positive_int(
    value: int, name: str, *, upper_bound: int | None = None
) -> int:
    if isinstance(value, bool) or not isinstance(value, int) or value < 1:
        raise ValueError(f"{name} must be an integer >= 1")
    if upper_bound is not None and value > upper_bound:
        raise ValueError(f"{name} must be <= {upper_bound}")
    return value


class GitHubReleaseResolver:
    """Read-only GitHub release and authoritative tag resolver.

    Authenticated requests (via ``GITHUB_TOKEN`` or ``GH_TOKEN`` with minimal
    read-only public-repo access) receive GitHub's higher authenticated rate
    limit (5,000 requests/hour vs. 60 requests/hour unauthenticated).

    Pass ``token=None`` to force anonymous requests, or omit ``token`` to read
    from ``GITHUB_TOKEN`` / ``GH_TOKEN`` automatically.
    """

    def __init__(
        self,
        *,
        transport: HttpTransport | None = None,
        token: str | None = _UNSET,
        timeout: float = DEFAULT_TIMEOUT_SECONDS,
        max_retries: int = DEFAULT_MAX_RETRIES,
        max_pages: int = MAX_PAGES_PER_REPO,
        max_requests: int = DEFAULT_MAX_REQUESTS_PER_RUN,
        max_response_bytes: int = MAX_RESPONSE_BYTES,
        sleep_fn: Callable[[float], None] | None = None,
    ) -> None:
        if (
            isinstance(timeout, bool)
            or not isinstance(timeout, (int, float))
            or not math.isfinite(timeout)
            or timeout <= 0
            or timeout > DEFAULT_TIMEOUT_SECONDS
        ):
            raise ValueError(
                f"timeout must be finite and in (0, {DEFAULT_TIMEOUT_SECONDS}]"
            )
        if (
            isinstance(max_retries, bool)
            or not isinstance(max_retries, int)
            or max_retries < 0
            or max_retries > DEFAULT_MAX_RETRIES
        ):
            raise ValueError(
                f"max_retries must be an integer in [0, {DEFAULT_MAX_RETRIES}]"
            )

        _validate_positive_int(max_pages, "max_pages", upper_bound=MAX_PAGES_PER_REPO)
        _validate_positive_int(max_requests, "max_requests")
        _validate_positive_int(
            max_response_bytes, "max_response_bytes", upper_bound=MAX_RESPONSE_BYTES
        )

        resolved_token: str | None
        if token is _UNSET:
            resolved_token = resolve_github_token()
        elif token is None:
            resolved_token = None
        else:
            resolved_token = _validate_token(token)

        self._transport: HttpTransport = (
            transport if transport is not None else UrllibTransport()
        )
        self._token = resolved_token
        self._timeout = float(timeout)
        self._max_retries = max_retries
        self._max_pages = max_pages
        self._max_requests = max_requests
        self._max_response_bytes = max_response_bytes
        self._sleep = time.sleep if sleep_fn is None else sleep_fn
        self._last_ctx = _RunContext()

    @property
    def request_count(self) -> int:
        """Total number of HTTP requests issued in the most recent run."""
        return self._last_ctx.request_count

    def resolve_inventory(self, report: InventoryReport) -> list[ResolutionResult]:
        """Resolve all inputs in an ``InventoryReport`` in a fresh per-run context."""
        validate_inventory(report)
        ctx = _RunContext()
        self._last_ctx = ctx

        # Group pre-existing discovery/annotation errors by input_name.
        global_errors = [err for err in report.errors if err.input_name is None]
        per_input_errors: dict[str, PlanError] = {}
        for err in report.errors:
            if err.input_name is not None and err.input_name not in per_input_errors:
                per_input_errors[err.input_name] = err

        results: list[ResolutionResult] = []
        for record in sorted(report.inputs, key=lambda item: item.name):
            current_ref = record.github.ref if record.github is not None else None
            if record.name in per_input_errors:
                err = per_input_errors[record.name]
                results.append(
                    ResolutionResult(
                        input_name=record.name,
                        status=PlanStatus.ERROR,
                        reason=err.message,
                        current_ref=current_ref,
                        error=err,
                    )
                )
            elif (
                global_errors and record.classification not in _NON_CANDIDATE_STATUS_MAP
            ):
                err = global_errors[0]
                results.append(
                    ResolutionResult(
                        input_name=record.name,
                        status=PlanStatus.ERROR,
                        reason=f"inventory has blocking error: {err.message}",
                        current_ref=current_ref,
                        error=PlanError(
                            code=err.code,
                            message=err.message,
                            input_name=record.name,
                            line=err.line,
                        ),
                    )
                )
            else:
                results.append(self._resolve_input_with_ctx(record, ctx))
        return results

    def resolve_input(self, record: InputRecord) -> ResolutionResult:
        """Resolve a single ``InputRecord`` in a fresh per-run context."""
        ctx = _RunContext()
        self._last_ctx = ctx
        return self._resolve_input_with_ctx(record, ctx)

    def _resolve_input_with_ctx(
        self, record: InputRecord, ctx: _RunContext
    ) -> ResolutionResult:
        if record.classification in _NON_CANDIDATE_STATUS_MAP:
            status, reason = _NON_CANDIDATE_STATUS_MAP[record.classification]
            current_ref = record.github.ref if record.github is not None else None
            return ResolutionResult(
                input_name=record.name,
                status=status,
                reason=reason,
                current_ref=current_ref,
            )

        if record.github is None or not record.github.ref or record.ref_span is None:
            msg = "candidate input is missing required GitHub metadata or ref_span"
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.ERROR,
                reason=msg,
                current_ref=record.github.ref if record.github is not None else None,
                error=PlanError(
                    code=ErrorCode.SCHEMA_ERROR,
                    message=msg,
                    input_name=record.name,
                    line=record.binding_span.start_line,
                ),
            )

        owner = record.github.owner
        repo = record.github.repo
        current_ref = record.github.ref

        compiled_regex: CompiledVersionRegex | None = None
        if record.classification == InputClassification.CANDIDATE_CUSTOM_REGEX:
            if (
                record.annotation is None
                or record.annotation.kind != AnnotationKind.VERSION_REGEX
                or not record.annotation.pattern
            ):
                msg = "candidate_custom_regex input is missing version_regex annotation"
                return ResolutionResult(
                    input_name=record.name,
                    status=PlanStatus.ERROR,
                    reason=msg,
                    current_ref=current_ref,
                    error=PlanError(
                        code=ErrorCode.SCHEMA_ERROR,
                        message=msg,
                        input_name=record.name,
                        line=record.binding_span.start_line,
                    ),
                )
            try:
                compiled_regex = compile_version_regex(record.annotation.pattern)
            except ValueError as exc:
                msg = f"invalid version-regex annotation: {exc}"
                return ResolutionResult(
                    input_name=record.name,
                    status=PlanStatus.ERROR,
                    reason=msg,
                    current_ref=current_ref,
                    error=PlanError(
                        code=ErrorCode.ANNOTATION_ERROR,
                        message=msg,
                        input_name=record.name,
                        line=record.annotation.line,
                    ),
                )
            current_semver = compiled_regex.match_tag(current_ref)
            if current_semver is None:
                msg = f"current ref {current_ref!r} does not match version-regex as strict stable SemVer"
                return ResolutionResult(
                    input_name=record.name,
                    status=PlanStatus.ERROR,
                    reason=msg,
                    current_ref=current_ref,
                    error=PlanError(
                        code=ErrorCode.ANNOTATION_ERROR,
                        message=msg,
                        input_name=record.name,
                        line=record.annotation.line,
                    ),
                )
        else:
            current_semver = parse_strict_stable_semver(
                current_ref, allow_v_prefix=True
            )
            if current_semver is None:
                msg = f"current ref {current_ref!r} does not parse as strict stable SemVer"
                return ResolutionResult(
                    input_name=record.name,
                    status=PlanStatus.ERROR,
                    reason=msg,
                    current_ref=current_ref,
                    error=PlanError(
                        code=ErrorCode.SCHEMA_ERROR,
                        message=msg,
                        input_name=record.name,
                        line=record.binding_span.start_line,
                    ),
                )

        # Step 1: Authoritative ref verification for the current ref.
        try:
            current_check = self._check_ref(owner, repo, current_ref, ctx)
        except _ApiFailure as exc:
            return self._make_api_error(record.name, current_ref, exc.message)

        if current_check.is_branch and current_check.is_tag:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.AMBIGUOUS_REF_COLLISION,
                reason=f"current ref {current_ref!r} exists as both a branch and a tag",
                current_ref=current_ref,
            )
        if current_check.is_branch and not current_check.is_tag:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.BRANCH_REF_DETECTED,
                reason=f"current ref {current_ref!r} is a branch, not a tag",
                current_ref=current_ref,
            )
        if not current_check.is_tag and not current_check.is_branch:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.CURRENT_REF_MISSING,
                reason=f"current ref {current_ref!r} does not exist as a tag or branch",
                current_ref=current_ref,
            )

        # Step 2: Fetch and filter stable GitHub Release candidates.
        try:
            releases = self._fetch_releases(owner, repo, ctx)
        except _ApiFailure as exc:
            return self._make_api_error(record.name, current_ref, exc.message)

        candidates = self._extract_candidates(releases, compiled_regex)
        if not candidates:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.NO_STABLE_RELEASES,
                reason=f"no eligible stable GitHub releases found for {owner}/{repo}",
                current_ref=current_ref,
            )

        # Step 3: Compare by numeric SemVer (major, minor, patch) only.
        max_tuple = max((c.major, c.minor, c.patch) for c in candidates)
        current_tuple = (
            current_semver.major,
            current_semver.minor,
            current_semver.patch,
        )

        if max_tuple < current_tuple:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.CURRENT_NEWER_THAN_LATEST,
                reason=(
                    f"current version {current_semver.version} is newer than highest "
                    f"eligible stable release {max_tuple[0]}.{max_tuple[1]}.{max_tuple[2]}"
                ),
                current_ref=current_ref,
            )

        if max_tuple == current_tuple:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.UP_TO_DATE,
                reason=f"already at latest stable version {current_semver.version}",
                current_ref=current_ref,
            )

        tied = [c for c in candidates if (c.major, c.minor, c.patch) == max_tuple]
        winner = min(tied, key=lambda c: c.tag_name)

        # Step 4: Authoritative ref verification for the winning target tag.
        try:
            target_check = self._check_ref(owner, repo, winner.tag_name, ctx)
        except _ApiFailure as exc:
            return self._make_api_error(record.name, current_ref, exc.message)

        if target_check.is_tag and target_check.is_branch:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.TARGET_REF_COLLISION,
                reason=f"target release tag {winner.tag_name!r} also exists as a branch",
                current_ref=current_ref,
            )
        if not target_check.is_tag:
            return ResolutionResult(
                input_name=record.name,
                status=PlanStatus.TARGET_REF_MISSING,
                reason=f"target release tag {winner.tag_name!r} does not exist as a git tag",
                current_ref=current_ref,
            )

        return ResolutionResult(
            input_name=record.name,
            status=PlanStatus.UPDATE_PLANNED,
            reason=f"stable release {winner.tag_name} ({winner.version}) available",
            current_ref=current_ref,
            target_ref=winner.tag_name,
            selected_candidate=winner,
        )

    def _make_api_error(
        self, input_name: str, current_ref: str | None, message: str
    ) -> ResolutionResult:
        safe_message = redact_secrets(message, self._token)
        return ResolutionResult(
            input_name=input_name,
            status=PlanStatus.ERROR,
            reason=safe_message,
            current_ref=current_ref,
            error=PlanError(
                code=ErrorCode.API_ERROR,
                message=safe_message,
                input_name=input_name,
            ),
        )

    def _build_headers(self) -> dict[str, str]:
        headers = {
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": GITHUB_API_VERSION,
            "User-Agent": USER_AGENT,
        }
        if self._token:
            headers["Authorization"] = f"Bearer {self._token}"
        return headers

    def _request_json(
        self,
        url: str,
        *,
        enc_owner: str,
        enc_repo: str,
        endpoint_kind: str,
        ctx: _RunContext,
        enc_ref: str | None = None,
    ) -> tuple[Any, HttpResponse]:
        try:
            current_url = _canonicalize_endpoint_url(
                url,
                enc_owner=enc_owner,
                enc_repo=enc_repo,
                endpoint_kind=endpoint_kind,
                enc_ref=enc_ref,
            )
        except TransportError as exc:
            raise _ApiFailure(str(exc)) from None

        headers = self._build_headers()
        last_error: str | None = None

        for attempt in range(self._max_retries + 1):
            hop_url = current_url
            retry_attempt = False

            for hop in range(MAX_REDIRECTS + 1):
                if ctx.request_count >= self._max_requests:
                    raise _ApiFailure(
                        f"request_budget_exceeded: reached per-run limit of {self._max_requests} requests"
                    )
                ctx.request_count += 1

                try:
                    response = self._transport.get(
                        hop_url,
                        headers,
                        timeout=self._timeout,
                        max_bytes=self._max_response_bytes,
                    )
                except TransportError as exc:
                    last_error = str(exc)
                    if exc.retryable and attempt < self._max_retries:
                        self._sleep(min(0.5 * (2**attempt), 4.0))
                        retry_attempt = True
                        break
                    raise _ApiFailure(
                        f"network/transport error: {last_error}"
                    ) from None

                # Verify effective response URL stayed on the expected endpoint.
                try:
                    _canonicalize_endpoint_url(
                        response.url,
                        enc_owner=enc_owner,
                        enc_repo=enc_repo,
                        endpoint_kind=endpoint_kind,
                        enc_ref=enc_ref,
                    )
                except TransportError as exc:
                    raise _ApiFailure(f"untrusted response URL: {exc}") from None

                if len(response.body) > self._max_response_bytes:
                    raise _ApiFailure(
                        f"response exceeded maximum size of {self._max_response_bytes} bytes"
                    )

                status = response.status
                if status in (301, 302, 303, 307, 308):
                    location = response.get_header("Location")
                    if not location:
                        raise _ApiFailure(
                            f"HTTP {status} redirect without Location header"
                        )
                    if hop >= MAX_REDIRECTS:
                        raise _ApiFailure(f"too many redirects (>{MAX_REDIRECTS})")
                    try:
                        joined = urllib.parse.urljoin(hop_url, location)
                        hop_url = _canonicalize_endpoint_url(
                            joined,
                            enc_owner=enc_owner,
                            enc_repo=enc_repo,
                            endpoint_kind=endpoint_kind,
                            enc_ref=enc_ref,
                        )
                    except (ValueError, TransportError) as exc:
                        raise _ApiFailure(f"unsafe redirect: {exc}") from None
                    continue

                if status == 200:
                    try:
                        payload = json.loads(
                            response.body.decode("utf-8"),
                            parse_constant=_reject_json_constant,
                        )
                    except (
                        UnicodeDecodeError,
                        json.JSONDecodeError,
                        ValueError,
                        RecursionError,
                    ) as exc:
                        raise _ApiFailure(
                            f"malformed_payload: invalid JSON response ({exc})"
                        ) from None
                    return payload, response

                if status == 401:
                    raise _ApiFailure(
                        "HTTP 401 Unauthorized: invalid or expired GitHub credentials"
                    )
                if status == 403:
                    remaining = response.get_header("X-RateLimit-Remaining")
                    reset = _sanitize_rate_limit_reset(
                        response.get_header("X-RateLimit-Reset")
                    )
                    if remaining == "0":
                        detail = f" (reset={reset})" if reset else ""
                        raise _ApiFailure(f"HTTP 403 rate_limit_exceeded{detail}")
                    raise _ApiFailure(
                        "HTTP 403 Forbidden: access denied or secondary rate limit"
                    )
                if status == 404:
                    raise _ApiFailure(
                        "HTTP 404 Not Found: repository or endpoint not found"
                    )
                if status == 429:
                    retry_after = _sanitize_retry_after(
                        response.get_header("Retry-After")
                    )
                    detail = f" (retry-after={retry_after})" if retry_after else ""
                    raise _ApiFailure(
                        f"HTTP 429 Too Many Requests: rate_limit_exceeded{detail}"
                    )
                if 500 <= status <= 599:
                    last_error = f"HTTP {status} server error"
                    if attempt < self._max_retries:
                        self._sleep(min(0.5 * (2**attempt), 4.0))
                        retry_attempt = True
                        break
                    raise _ApiFailure(
                        f"{last_error} after {self._max_retries + 1} attempts"
                    )

                raise _ApiFailure(f"unexpected HTTP status {status}")

            if not retry_attempt:
                break

        raise _ApiFailure(last_error or "unknown transport error")

    def _fetch_releases(
        self, owner: str, repo: str, ctx: _RunContext
    ) -> list[_ValidatedRelease]:
        try:
            enc_owner = _validate_repo_segment(owner, "owner")
            enc_repo = _validate_repo_segment(repo, "repo")
        except ValueError as exc:
            raise _ApiFailure(str(exc)) from None

        cache_key = (enc_owner.lower(), enc_repo.lower())
        cached = ctx.releases_cache.get(cache_key)
        if cached is not None:
            if isinstance(cached, _CachedFailure):
                raise _ApiFailure(cached.message)
            return cached

        next_url: str | None = (
            f"{GITHUB_API_ORIGIN}/repos/{enc_owner}/{enc_repo}/releases?per_page={PER_PAGE}"
        )
        visited: set[str] = set()
        all_releases: list[_ValidatedRelease] = []

        try:
            for page in range(1, self._max_pages + 1):
                assert next_url is not None
                if next_url in visited:
                    raise _ApiFailure(
                        "pagination_loop: duplicate Link next URL detected"
                    )
                visited.add(next_url)

                payload, response = self._request_json(
                    next_url,
                    enc_owner=enc_owner,
                    enc_repo=enc_repo,
                    endpoint_kind="releases",
                    ctx=ctx,
                )
                if not isinstance(payload, list):
                    raise _ApiFailure(
                        "malformed_payload: releases response is not a JSON array"
                    )
                if len(payload) > PER_PAGE:
                    raise _ApiFailure(
                        f"malformed_payload: releases page exceeded {PER_PAGE} entries"
                    )

                for item in payload:
                    if not isinstance(item, dict):
                        raise _ApiFailure(
                            "malformed_payload: release entry is not a JSON object"
                        )
                    tag_name = item.get("tag_name")
                    draft = item.get("draft")
                    prerelease = item.get("prerelease")
                    if not isinstance(tag_name, str):
                        raise _ApiFailure(
                            "malformed_payload: release missing string tag_name"
                        )
                    if not isinstance(draft, bool):
                        raise _ApiFailure(
                            "malformed_payload: release missing boolean draft"
                        )
                    if not isinstance(prerelease, bool):
                        raise _ApiFailure(
                            "malformed_payload: release missing boolean prerelease"
                        )

                    raw_id = item.get("id")
                    release_id = (
                        raw_id
                        if isinstance(raw_id, int) and not isinstance(raw_id, bool)
                        else None
                    )
                    raw_html = item.get("html_url")
                    html_url = raw_html if isinstance(raw_html, str) else None
                    raw_pub = item.get("published_at")
                    published_at = raw_pub if isinstance(raw_pub, str) else None

                    all_releases.append(
                        _ValidatedRelease(
                            tag_name=tag_name,
                            draft=draft,
                            prerelease=prerelease,
                            release_id=release_id,
                            html_url=html_url,
                            published_at=published_at,
                        )
                    )

                try:
                    candidate_next = _extract_next_link(response.get_headers("Link"))
                except ValueError as exc:
                    raise _ApiFailure(f"malformed Link header: {exc}") from None

                if candidate_next is None:
                    break

                if page == self._max_pages:
                    raise _ApiFailure(
                        f"pagination_truncated: repository {owner}/{repo} exceeded "
                        f"{self._max_pages} release pages"
                    )

                try:
                    next_url = _canonicalize_endpoint_url(
                        candidate_next,
                        enc_owner=enc_owner,
                        enc_repo=enc_repo,
                        endpoint_kind="releases",
                        allow_numeric_repo_pagination=True,
                    )
                except TransportError as exc:
                    raise _ApiFailure(f"unsafe pagination Link URL: {exc}") from None
        except _ApiFailure as failure:
            ctx.releases_cache[cache_key] = _CachedFailure(
                redact_secrets(failure.message, self._token)
            )
            raise

        ctx.releases_cache[cache_key] = all_releases
        return all_releases

    def _check_ref(
        self, owner: str, repo: str, ref: str, ctx: _RunContext
    ) -> _RefCheckOutcome:
        try:
            enc_owner = _validate_repo_segment(owner, "owner")
            enc_repo = _validate_repo_segment(repo, "repo")
            enc_ref = _validate_ref_segment(ref)
        except ValueError as exc:
            raise _ApiFailure(str(exc)) from None

        cache_key = (enc_owner.lower(), enc_repo.lower(), ref)
        cached = ctx.ref_cache.get(cache_key)
        if cached is not None:
            if isinstance(cached, _CachedFailure):
                raise _ApiFailure(cached.message)
            return cached

        try:
            is_tag = self._check_matching_refs_kind(
                enc_owner, enc_repo, enc_ref, "tags", f"refs/tags/{ref}", ctx
            )
            is_branch = self._check_matching_refs_kind(
                enc_owner, enc_repo, enc_ref, "heads", f"refs/heads/{ref}", ctx
            )
        except _ApiFailure as failure:
            ctx.ref_cache[cache_key] = _CachedFailure(
                redact_secrets(failure.message, self._token)
            )
            raise

        outcome = _RefCheckOutcome(is_tag=is_tag, is_branch=is_branch)
        ctx.ref_cache[cache_key] = outcome
        return outcome

    def _check_matching_refs_kind(
        self,
        enc_owner: str,
        enc_repo: str,
        enc_ref: str,
        kind: str,
        expected_full_ref: str,
        ctx: _RunContext,
    ) -> bool:
        next_url: str | None = (
            f"{GITHUB_API_ORIGIN}/repos/{enc_owner}/{enc_repo}/git/matching-refs/{kind}/{enc_ref}"
        )
        visited: set[str] = set()

        for page in range(1, self._max_pages + 1):
            assert next_url is not None
            if next_url in visited:
                raise _ApiFailure(
                    "pagination_loop: duplicate matching-refs Link next URL"
                )
            visited.add(next_url)

            payload, response = self._request_json(
                next_url,
                enc_owner=enc_owner,
                enc_repo=enc_repo,
                endpoint_kind=kind,
                enc_ref=enc_ref,
                ctx=ctx,
            )
            if self._has_exact_ref(payload, expected_full_ref):
                return True

            try:
                candidate_next = _extract_next_link(response.get_headers("Link"))
            except ValueError as exc:
                raise _ApiFailure(
                    f"malformed matching-refs Link header: {exc}"
                ) from None

            if candidate_next is None:
                return False

            if page == self._max_pages:
                raise _ApiFailure(
                    f"pagination_truncated: matching-refs/{kind} exceeded {self._max_pages} pages"
                )

            try:
                next_url = _canonicalize_endpoint_url(
                    candidate_next,
                    enc_owner=enc_owner,
                    enc_repo=enc_repo,
                    endpoint_kind=kind,
                    enc_ref=enc_ref,
                )
            except TransportError as exc:
                raise _ApiFailure(
                    f"unsafe matching-refs pagination Link URL: {exc}"
                ) from None

        return False

    @staticmethod
    def _has_exact_ref(payload: Any, expected_full_ref: str) -> bool:
        if not isinstance(payload, list):
            raise _ApiFailure(
                "malformed_payload: matching-refs response is not a JSON array"
            )
        found = False
        for item in payload:
            if not isinstance(item, dict) or not isinstance(item.get("ref"), str):
                raise _ApiFailure(
                    "malformed_payload: matching-refs entry missing string ref"
                )
            if item["ref"] == expected_full_ref:
                found = True
        return found

    @staticmethod
    def _extract_candidates(
        releases: list[_ValidatedRelease],
        compiled_regex: CompiledVersionRegex | None,
    ) -> list[ReleaseCandidate]:
        candidates: list[ReleaseCandidate] = []
        for item in releases:
            if item.draft or item.prerelease:
                continue
            tag_name = item.tag_name
            if (
                not tag_name
                or tag_name in (".", "..")
                or not SAFE_REF_RE.fullmatch(tag_name)
            ):
                continue

            parsed: ParsedSemVer | None
            if compiled_regex is not None:
                parsed = compiled_regex.match_tag(tag_name)
            else:
                parsed = parse_strict_stable_semver(tag_name, allow_v_prefix=True)

            if parsed is None:
                continue

            candidates.append(
                ReleaseCandidate(
                    tag_name=tag_name,
                    version=parsed.version,
                    major=parsed.major,
                    minor=parsed.minor,
                    patch=parsed.patch,
                    build_metadata=parsed.build_metadata,
                    release_id=item.release_id,
                    html_url=item.html_url,
                    published_at=item.published_at,
                )
            )
        return candidates
