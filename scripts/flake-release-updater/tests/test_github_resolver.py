"""Offline mocked tests for GitHub stable release resolution and tag checks (nix-dsm.4)."""

from __future__ import annotations

import email.message
import http.client
import io
import json
import urllib.error
import urllib.parse
from collections.abc import Mapping, Sequence
from dataclasses import asdict
from pathlib import Path
from typing import Any

import jsonschema
import pytest
from flake_release_updater.github_resolver import (
    DEFAULT_MAX_RETRIES,
    DEFAULT_TIMEOUT_SECONDS,
    GITHUB_API_ORIGIN,
    GITHUB_API_VERSION,
    MAX_PAGES_PER_REPO,
    MAX_RESPONSE_BYTES,
    USER_AGENT,
    GitHubReleaseResolver,
    HttpResponse,
    TransportError,
    UrllibTransport,
    redact_secrets,
    resolve_github_token,
)
from flake_release_updater.models import (
    Annotation,
    AnnotationKind,
    ByteSpan,
    DeclarationForm,
    ErrorCode,
    GitHubRefInfo,
    InputClassification,
    InputRecord,
    InventoryReport,
    LockCorroboration,
    LockCorroborationStatus,
    PlanError,
    PlanStatus,
)

SCHEMAS_DIR = Path(__file__).resolve().parent.parent / "schemas"
CANDIDATE_SCHEMA = json.loads(
    (SCHEMAS_DIR / "candidate.schema.json").read_text(encoding="utf-8")
)


class MockTransport:
    """Deterministic offline single-hop HTTP transport recording every request."""

    def __init__(self, routes: Mapping[str, Any]) -> None:
        self._routes: dict[str, Any] = dict(routes)
        self.calls: list[tuple[str, dict[str, str]]] = []

    def get(
        self,
        url: str,
        headers: Mapping[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse:
        self.calls.append((url, dict(headers)))
        if url not in self._routes:
            return HttpResponse(
                status=404, headers={}, body=b'{"message":"Not Found"}', url=url
            )

        entry = self._routes[url]
        if isinstance(entry, list):
            if not entry:
                raise AssertionError(f"mock route exhausted for {url}")
            entry = entry.pop(0)

        if callable(entry):
            entry = entry(url, headers, timeout, max_bytes)

        if isinstance(entry, Exception):
            raise entry
        if isinstance(entry, HttpResponse) and entry.url == "":
            return HttpResponse(
                status=entry.status, headers=entry.headers, body=entry.body, url=url
            )
        return entry


def _json_response(
    payload: Any,
    *,
    status: int = 200,
    headers: Mapping[str, str] | Sequence[tuple[str, str]] | None = None,
    url: str = "",
) -> HttpResponse:
    return HttpResponse(
        status=status,
        headers=headers if headers is not None else {},
        body=json.dumps(payload).encode("utf-8"),
        url=url,
    )


def _make_input(
    name: str,
    *,
    owner: str = "example",
    repo: str = "tool",
    ref: str | None = "v1.7.0",
    classification: InputClassification = InputClassification.CANDIDATE_SEMVER,
    annotation: Annotation | None = None,
    ref_span: ByteSpan | None | object = ...,
) -> InputRecord:
    span = ByteSpan(start_byte=0, end_byte=10, start_line=1, start_col=1)
    github = (
        GitHubRefInfo(owner=owner, repo=repo, ref=ref)
        if classification
        not in (
            InputClassification.UNSUPPORTED_URL_FORM,
            InputClassification.DYNAMIC_URL,
        )
        else None
    )
    resolved_ref_span = (span if ref else None) if ref_span is ... else ref_span
    return InputRecord(
        name=name,
        declaration_form=DeclarationForm.DOTTED,
        is_flake=True,
        url_literal=f"github:{owner}/{repo}/{ref}" if github and ref else None,
        binding_span=span,
        url_span=span,
        ref_span=resolved_ref_span,  # type: ignore[arg-type]
        classification=classification,
        lock_corroboration=LockCorroboration(status=LockCorroborationStatus.MATCHED),
        github=github,
        annotation=annotation,
    )


def _ref_routes(
    owner: str,
    repo: str,
    ref: str,
    *,
    is_tag: bool = True,
    is_branch: bool = False,
    extra_tags: list[str] | None = None,
    extra_heads: list[str] | None = None,
) -> dict[str, HttpResponse]:
    tags = [{"ref": f"refs/tags/{t}"} for t in (extra_tags or [])]
    if is_tag:
        tags.append({"ref": f"refs/tags/{ref}"})
    heads = [{"ref": f"refs/heads/{h}"} for h in (extra_heads or [])]
    if is_branch:
        heads.append({"ref": f"refs/heads/{ref}"})
    enc_ref = urllib.parse.quote(ref, safe="")
    return {
        f"{GITHUB_API_ORIGIN}/repos/{owner}/{repo}/git/matching-refs/tags/{enc_ref}": _json_response(
            tags
        ),
        f"{GITHUB_API_ORIGIN}/repos/{owner}/{repo}/git/matching-refs/heads/{enc_ref}": _json_response(
            heads
        ),
    }


def _release(
    tag_name: str,
    *,
    draft: bool = False,
    prerelease: bool = False,
    release_id: int = 1,
    published_at: str = "2026-01-01T00:00:00Z",
) -> dict[str, Any]:
    return {
        "tag_name": tag_name,
        "draft": draft,
        "prerelease": prerelease,
        "id": release_id,
        "html_url": f"https://github.com/example/tool/releases/tag/{tag_name}",
        "published_at": published_at,
    }


def test_pagination_numeric_semver_gt9_and_prerelease_filtering() -> None:
    """Paginates releases, ignores timestamps/lexical order, and excludes prereleases."""
    page1_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    page2_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100&page=2"
    routes: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.9.0", is_tag=True),
        **_ref_routes("example", "tool", "v1.10.0", is_tag=True),
        page1_url: _json_response(
            [
                _release("v1.9.1", release_id=10, published_at="2026-12-01T00:00:00Z"),
                _release("v2.0.0", draft=True, release_id=11),
                _release("v2.1.0", prerelease=True, release_id=12),
                _release("v3.0.0-rc.1", prerelease=False, release_id=13),
                _release(
                    "", release_id=15
                ),  # empty tag_name filtered as ineligible, not api_error
            ],
            headers=[
                (
                    "Link",
                    f'<{page2_url}>; rel="prev next", <{page2_url}>; title="a,b"; rel="last"',
                )
            ],
        ),
        page2_url: _json_response(
            [_release("v1.10.0", release_id=14, published_at="2025-01-01T00:00:00Z")]
        ),
    }

    transport = MockTransport(routes)
    resolver = GitHubReleaseResolver(
        transport=transport, token=None, sleep_fn=lambda _: None
    )
    result = resolver.resolve_input(_make_input("tool", ref="v1.9.0"))

    assert result.status == PlanStatus.UPDATE_PLANNED
    assert result.target_ref == "v1.10.0"
    assert result.selected_candidate is not None
    assert result.selected_candidate.version == "1.10.0"
    jsonschema.validate(asdict(result.selected_candidate), CANDIDATE_SCHEMA)

    # Verify exact request headers (anonymous mode).
    _, req_headers = transport.calls[0]
    assert req_headers["Accept"] == "application/vnd.github+json"
    assert req_headers["X-GitHub-Api-Version"] == GITHUB_API_VERSION
    assert req_headers["User-Agent"] == USER_AGENT
    assert "Authorization" not in req_headers


def test_repeated_link_headers_and_numeric_repository_pagination() -> None:
    """Preserves repeated Link headers and canonicalizes /repositories/{id}/releases links."""
    page1_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    page2_canonical = (
        f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100&page=2"
    )
    routes: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.0.0", is_tag=True),
        **_ref_routes("example", "tool", "v2.0.0", is_tag=True),
        page1_url: _json_response(
            [_release("v1.0.0")],
            headers=[
                (
                    "Link",
                    f'<{GITHUB_API_ORIGIN}/repositories/42/releases?per_page=100&page=2>; rel="next"',
                ),
                (
                    "Link",
                    f'<{GITHUB_API_ORIGIN}/repositories/42/releases?per_page=100&page=2>; rel="last"',
                ),
            ],
        ),
        page2_canonical: _json_response([_release("v2.0.0")]),
    }

    resolver = GitHubReleaseResolver(
        transport=MockTransport(routes), token=None, sleep_fn=lambda _: None
    )
    result = resolver.resolve_input(_make_input("tool", ref="v1.0.0"))
    assert result.status == PlanStatus.UPDATE_PLANNED
    assert result.target_ref == "v2.0.0"


def test_matching_refs_pagination_catches_second_page_branch_collision() -> None:
    """A target head found on page 2 of matching-refs produces target_ref_collision."""
    heads_p1 = f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/heads/v1.8.0"
    heads_p2 = (
        f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/heads/v1.8.0?page=2"
    )
    routes: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.7.0", is_tag=True),
        f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/tags/v1.8.0": _json_response(
            [{"ref": "refs/tags/v1.8.0"}]
        ),
        heads_p1: _json_response(
            [{"ref": "refs/heads/v1.8.0-other"}],
            headers={"Link": f'<{heads_p2}>; rel="next"'},
        ),
        heads_p2: _json_response([{"ref": "refs/heads/v1.8.0"}]),
        f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100": _json_response(
            [_release("v1.8.0")]
        ),
    }

    resolver = GitHubReleaseResolver(
        transport=MockTransport(routes), token=None, sleep_fn=lambda _: None
    )
    result = resolver.resolve_input(_make_input("tool", ref="v1.7.0"))
    assert result.status == PlanStatus.TARGET_REF_COLLISION


def test_custom_version_regex_unsafe_tag_and_captured_prerelease_excluded() -> None:
    """Custom regex preserves exact tag, rejects unsafe tags and captured prereleases."""
    releases_url = f"{GITHUB_API_ORIGIN}/repos/example/custom/releases?per_page=100"
    routes: dict[str, Any] = {
        **_ref_routes("example", "custom", "release-1.2.0", is_tag=True),
        **_ref_routes("example", "custom", "release-1.12.3", is_tag=True),
        releases_url: _json_response(
            [
                _release("release-1.2.0"),
                _release("release-1.12.3"),
                _release("release-2.0.0-alpha.1"),  # prerelease captured -> rejected
                _release("release-9.9.9/evil"),  # unsafe ref char '/' -> rejected
            ]
        ),
    }

    record = _make_input(
        "custom",
        owner="example",
        repo="custom",
        ref="release-1.2.0",
        classification=InputClassification.CANDIDATE_CUSTOM_REGEX,
        annotation=Annotation(
            kind=AnnotationKind.VERSION_REGEX,
            line=5,
            pattern=r"^release-(?<version>[^/]+)$",
        ),
    )

    resolver = GitHubReleaseResolver(
        transport=MockTransport(routes), token=None, sleep_fn=lambda _: None
    )
    result = resolver.resolve_input(record)
    assert result.status == PlanStatus.UPDATE_PLANNED
    assert result.target_ref == "release-1.12.3"


def test_equal_version_aliases_and_deterministic_tie_breaking() -> None:
    """Equal precedence is up_to_date; higher equal-precedence ties pick smallest tag_name."""
    releases_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    routes_eq: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.7.0+meta.1", is_tag=True),
        releases_url: _json_response([_release("1.7.0"), _release("v1.7.0+meta.2")]),
    }
    res_eq = GitHubReleaseResolver(
        transport=MockTransport(routes_eq), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("tool", ref="v1.7.0+meta.1"))
    assert res_eq.status == PlanStatus.UP_TO_DATE

    routes_tie: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.7.0", is_tag=True),
        **_ref_routes("example", "tool", "1.8.0", is_tag=True),
        releases_url: _json_response(
            [_release("v1.8.0+z"), _release("v1.8.0+a"), _release("1.8.0")]
        ),
    }
    res_tie = GitHubReleaseResolver(
        transport=MockTransport(routes_tie), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res_tie.status == PlanStatus.UPDATE_PLANNED
    assert res_tie.target_ref == "1.8.0"


def test_no_downgrade_no_releases_and_branch_only_target_no_fallback() -> None:
    """No downgrade, no_stable_releases, and branch-only winning target has no fallback."""
    routes_newer: dict[str, Any] = {
        **_ref_routes("example", "newer", "v2.0.0", is_tag=True),
        f"{GITHUB_API_ORIGIN}/repos/example/newer/releases?per_page=100": _json_response(
            [_release("v1.9.0")]
        ),
    }
    assert (
        GitHubReleaseResolver(
            transport=MockTransport(routes_newer), token=None, sleep_fn=lambda _: None
        )
        .resolve_input(_make_input("newer", repo="newer", ref="v2.0.0"))
        .status
        == PlanStatus.CURRENT_NEWER_THAN_LATEST
    )

    routes_empty: dict[str, Any] = {
        **_ref_routes("example", "empty", "v1.0.0", is_tag=True),
        f"{GITHUB_API_ORIGIN}/repos/example/empty/releases?per_page=100": _json_response(
            []
        ),
    }
    assert (
        GitHubReleaseResolver(
            transport=MockTransport(routes_empty), token=None, sleep_fn=lambda _: None
        )
        .resolve_input(_make_input("empty", repo="empty", ref="v1.0.0"))
        .status
        == PlanStatus.NO_STABLE_RELEASES
    )

    # Winning target v2.0.0 is branch-only; older valid v1.5.0 must NOT be silently selected.
    routes_no_fallback: dict[str, Any] = {
        **_ref_routes("example", "nf", "v1.0.0", is_tag=True),
        **_ref_routes("example", "nf", "v2.0.0", is_tag=False, is_branch=True),
        **_ref_routes("example", "nf", "v1.5.0", is_tag=True),
        f"{GITHUB_API_ORIGIN}/repos/example/nf/releases?per_page=100": _json_response(
            [_release("v1.5.0"), _release("v2.0.0")]
        ),
    }
    res_nf = GitHubReleaseResolver(
        transport=MockTransport(routes_no_fallback), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("nf", repo="nf", ref="v1.0.0"))
    assert res_nf.status == PlanStatus.TARGET_REF_MISSING


def test_authoritative_ref_checks_and_order_independent_validation() -> None:
    """Distinguishes branch/collision/missing and validates all matching-refs entries."""
    routes_branch = _ref_routes(
        "example",
        "b",
        "v1.7.0",
        is_tag=False,
        is_branch=True,
        extra_tags=["v1.7.0-extra"],
    )
    assert (
        GitHubReleaseResolver(
            transport=MockTransport(routes_branch), token=None, sleep_fn=lambda _: None
        )
        .resolve_input(_make_input("b", repo="b", ref="v1.7.0"))
        .status
        == PlanStatus.BRANCH_REF_DETECTED
    )

    # Exact match followed by malformed element still fails closed (order-independent).
    tags_url = f"{GITHUB_API_ORIGIN}/repos/example/ord/git/matching-refs/tags/v1.7.0"
    routes_ord = {
        tags_url: _json_response([{"ref": "refs/tags/v1.7.0"}, {"bad": 123}]),
    }
    res_ord = GitHubReleaseResolver(
        transport=MockTransport(routes_ord), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("ord", repo="ord", ref="v1.7.0"))
    assert res_ord.status == PlanStatus.ERROR
    assert res_ord.error is not None
    assert "malformed_payload" in res_ord.error.message


def test_non_candidate_inputs_and_inventory_with_errors_make_zero_calls() -> None:
    """Non-candidates and inputs with existing report.errors make zero network calls."""
    transport = MockTransport({})
    resolver = GitHubReleaseResolver(
        transport=transport, token=None, sleep_fn=lambda _: None
    )

    report = InventoryReport(
        flake_path="flake.nix",
        flake_sha256="0" * 64,
        inputs=[
            _make_input(
                "z_commit", ref="a" * 40, classification=InputClassification.COMMIT_PIN
            ),
            _make_input(
                "y_branch",
                ref="main",
                classification=InputClassification.BRANCH_OR_NON_SEMVER,
            ),
            _make_input("x_noref", ref=None, classification=InputClassification.NO_REF),
            _make_input(
                "w_skip",
                ref="v1.0.0",
                classification=InputClassification.SKIPPED_BY_ANNOTATION,
                annotation=Annotation(kind=AnnotationKind.SKIP, line=1),
            ),
            _make_input(
                "a_bad_ann",
                ref="v1.0.0",
                classification=InputClassification.CANDIDATE_SEMVER,
            ),
        ],
        errors=[
            PlanError(
                code=ErrorCode.ANNOTATION_ERROR,
                message="conflicting directives",
                input_name="a_bad_ann",
                line=2,
            )
        ],
    )

    results = resolver.resolve_inventory(report)
    by_name = {r.input_name: r for r in results}
    assert by_name["a_bad_ann"].status == PlanStatus.ERROR
    assert by_name["a_bad_ann"].error is not None
    assert by_name["a_bad_ann"].error.code == ErrorCode.ANNOTATION_ERROR
    assert transport.calls == []
    assert resolver.request_count == 0


def test_secret_redaction_on_final_failure_and_malformed_token_rejected() -> None:
    """Malformed tokens fail before I/O without leaking; final transport errors are redacted."""
    bad_secret = "ghp_secret_with_newline\r\nX-Injected: 1"
    with pytest.raises(ValueError) as exc_info:
        GitHubReleaseResolver(token=bad_secret)
    assert bad_secret not in str(exc_info.value)
    assert "ghp_secret" not in str(exc_info.value)

    with pytest.raises(ValueError) as exc_info2:
        resolve_github_token({"GITHUB_TOKEN": bad_secret})
    assert "ghp_secret" not in str(exc_info2.value)

    # Final failure is a secret-bearing TransportError; verify both reason & error.message redacted.
    secret = "ghp_very_secret_987654321"
    tags_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/tags/v1.7.0"
    transport = MockTransport(
        {
            tags_url: [
                TransportError(f"reset sending Bearer {secret}", retryable=True),
                TransportError(f"reset sending Bearer {secret}", retryable=True),
                TransportError(f"final reset sending Bearer {secret}", retryable=True),
            ]
        }
    )
    resolver = GitHubReleaseResolver(
        transport=transport, token=secret, max_retries=2, sleep_fn=lambda _: None
    )
    res = resolver.resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res.status == PlanStatus.ERROR
    assert res.error is not None
    assert secret not in res.error.message
    assert secret not in res.reason
    assert "[REDACTED]" in res.error.message
    assert resolver.request_count == 3


def test_transient_recovery_and_rate_limit_header_sanitization() -> None:
    """Recovers on transient 5xx and sanitizes malformed/multiline rate-limit headers."""
    tags_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/tags/v1.7.0"
    heads_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/heads/v1.7.0"
    releases_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    routes: dict[str, Any] = {
        tags_url: [
            _json_response({"message": "502"}, status=502),
            _json_response([{"ref": "refs/tags/v1.7.0"}]),
        ],
        heads_url: _json_response([]),
        releases_url: _json_response([_release("v1.7.0")]),
    }
    res = GitHubReleaseResolver(
        transport=MockTransport(routes),
        token=None,
        max_retries=2,
        sleep_fn=lambda _: None,
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res.status == PlanStatus.UP_TO_DATE

    # Malformed multiline Retry-After is omitted from diagnostic.
    routes_429 = {
        tags_url: _json_response(
            {"message": "rate limit"},
            status=429,
            headers={"Retry-After": "60\r\nFAKE-LINE"},
        )
    }
    res_429 = GitHubReleaseResolver(
        transport=MockTransport(routes_429), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res_429.status == PlanStatus.ERROR
    assert res_429.error is not None
    assert "\n" not in res_429.error.message
    assert "FAKE-LINE" not in res_429.error.message


def test_strict_json_parsing_and_path_validation_edge_cases() -> None:
    """Rejects NaN JSON, same-origin wrong endpoint, and redirect budget overrun."""
    tags_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/git/matching-refs/tags/v1.7.0"
    # NaN in JSON
    routes_nan = {
        tags_url: HttpResponse(
            status=200,
            headers={},
            body=b'[{"ref": "refs/tags/v1.7.0", "x": NaN}]',
            url=tags_url,
        )
    }
    res_nan = GitHubReleaseResolver(
        transport=MockTransport(routes_nan), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res_nan.status == PlanStatus.ERROR
    assert res_nan.error is not None
    assert "malformed_payload" in res_nan.error.message

    # Same-origin suffix path /releases-extra rejected
    rel_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    routes_suffix: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.7.0", is_tag=True),
        rel_url: _json_response(
            [_release("v1.7.0")],
            headers={
                "Link": f'<{GITHUB_API_ORIGIN}/repos/example/tool/releases-extra?page=2>; rel="next"'
            },
        ),
    }
    res_suffix = GitHubReleaseResolver(
        transport=MockTransport(routes_suffix), token=None, sleep_fn=lambda _: None
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res_suffix.status == PlanStatus.ERROR
    assert res_suffix.error is not None
    assert "unsafe pagination" in res_suffix.error.message

    # Redirect hop counts against max_requests=1
    routes_redir = {
        tags_url: HttpResponse(
            status=302,
            headers={"Location": f"{tags_url}?x=1"},
            body=b"",
            url=tags_url,
        )
    }
    res_redir = GitHubReleaseResolver(
        transport=MockTransport(routes_redir),
        token=None,
        max_requests=1,
        sleep_fn=lambda _: None,
    ).resolve_input(_make_input("tool", ref="v1.7.0"))
    assert res_redir.status == PlanStatus.ERROR
    assert res_redir.error is not None
    assert "request_budget_exceeded" in res_redir.error.message


def test_constructor_ceilings_and_per_run_cache_isolation() -> None:
    """Enforces safety ceilings and isolates caches/budgets per resolve_inventory run."""
    with pytest.raises(ValueError):
        GitHubReleaseResolver(max_pages=MAX_PAGES_PER_REPO + 1)
    with pytest.raises(ValueError):
        GitHubReleaseResolver(max_retries=DEFAULT_MAX_RETRIES + 1)
    with pytest.raises(ValueError):
        GitHubReleaseResolver(timeout=float("inf"))
    with pytest.raises(ValueError):
        GitHubReleaseResolver(timeout=DEFAULT_TIMEOUT_SECONDS + 1)
    with pytest.raises(ValueError):
        GitHubReleaseResolver(max_response_bytes=MAX_RESPONSE_BYTES + 1)

    # Two resolve_inventory runs on the same resolver see updated upstream state.
    rel_url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"
    routes: dict[str, Any] = {
        **_ref_routes("example", "tool", "v1.7.0", is_tag=True),
        **_ref_routes("example", "tool", "v1.8.0", is_tag=True),
        rel_url: [
            _json_response([_release("v1.7.0")]),
            _json_response([_release("v1.8.0")]),
        ],
    }
    resolver = GitHubReleaseResolver(
        transport=MockTransport(routes), token=None, sleep_fn=lambda _: None
    )
    inv = InventoryReport(
        flake_path="flake.nix",
        flake_sha256="0" * 64,
        inputs=[_make_input("tool", ref="v1.7.0")],
    )
    run1 = resolver.resolve_inventory(inv)
    run2 = resolver.resolve_inventory(inv)
    assert run1[0].status == PlanStatus.UP_TO_DATE
    assert run2[0].status == PlanStatus.UPDATE_PLANNED
    assert run2[0].target_ref == "v1.8.0"


def test_urllib_transport_offline_opener_edge_cases() -> None:
    """Exercises UrllibTransport directly with an offline fake opener."""

    class _FakeResp:
        def __init__(
            self,
            body: bytes,
            status: int = 200,
            headers: list[tuple[str, str]] | None = None,
        ):
            self._body = body
            self.status = status
            self.headers = email.message.Message()
            for k, v in headers or []:
                self.headers.add_header(k, v)

        def read(self, n: int = -1) -> bytes:
            return self._body[:n] if n >= 0 else self._body

        def __enter__(self) -> _FakeResp:
            return self

        def __exit__(self, *args: object) -> None:
            return None

    class _FakeOpener:
        def __init__(self, behavior: Any) -> None:
            self._behavior = behavior
            self.seen_urls: list[str] = []

        def open(self, req: Any, timeout: float = 0) -> Any:
            self.seen_urls.append(req.full_url)
            if isinstance(self._behavior, Exception):
                raise self._behavior
            return self._behavior

    url = f"{GITHUB_API_ORIGIN}/repos/example/tool/releases?per_page=100"

    # 1. Oversized response rejected
    t_big = UrllibTransport(opener=_FakeOpener(_FakeResp(b"x" * 20)))  # type: ignore[arg-type]
    with pytest.raises(TransportError, match="maximum size"):
        t_big.get(url, {}, timeout=5.0, max_bytes=10)

    # 2. Short Content-Length rejected as retryable TransportError
    t_short = UrllibTransport(
        opener=_FakeOpener(_FakeResp(b"[]", headers=[("Content-Length", "100")]))  # type: ignore[arg-type]
    )
    with pytest.raises(TransportError, match="incomplete") as exc_info:
        t_short.get(url, {}, timeout=5.0, max_bytes=1024)
    assert exc_info.value.retryable is True

    # 3. IncompleteRead normalized to retryable TransportError
    t_inc = UrllibTransport(
        opener=_FakeOpener(http.client.IncompleteRead(b"partial"))  # type: ignore[arg-type]
    )
    with pytest.raises(TransportError, match="HTTP protocol error") as exc_info2:
        t_inc.get(url, {}, timeout=5.0, max_bytes=1024)
    assert exc_info2.value.retryable is True

    # 4. HTTPError 302 returned as single-hop HttpResponse without reading body
    hdrs = email.message.Message()
    hdrs.add_header("Location", "https://evil.example/steal")
    http_err = urllib.error.HTTPError(url, 302, "Found", hdrs, io.BytesIO(b"ignored"))
    opener_302 = _FakeOpener(http_err)
    t_302 = UrllibTransport(opener=opener_302)  # type: ignore[arg-type]
    resp_302 = t_302.get(
        url, {"Authorization": "Bearer secret"}, timeout=5.0, max_bytes=1024
    )
    assert resp_302.status == 302
    assert resp_302.get_header("Location") == "https://evil.example/steal"
    assert opener_302.seen_urls == [url]  # never sent credential to evil.example


def test_default_resolver_reads_env_token_and_redaction_helper() -> None:
    """Default resolver uses GITHUB_TOKEN/GH_TOKEN; redact_secrets strips tokens."""
    assert resolve_github_token({"GITHUB_TOKEN": "tok1", "GH_TOKEN": "tok2"}) == "tok1"
    assert resolve_github_token({"GH_TOKEN": "tok2"}) == "tok2"
    assert resolve_github_token({}) is None

    redacted = redact_secrets("failed with Bearer tok1\nand tok1", token="tok1")
    assert "tok1" not in redacted
    assert "\n" not in redacted
    assert "[REDACTED]" in redacted
