"""Minimal typed contracts and invariant validators shared across nix-dsm stories."""

from __future__ import annotations

import re
from dataclasses import asdict, dataclass, field
from enum import Enum, IntEnum
from typing import Any

SCHEMA_VERSION = "1.0"
SAFE_REF_RE = re.compile(r"^[A-Za-z0-9._+-]+$")


class ContractViolationError(ValueError):
    """Raised when a report violates cross-record contract invariants."""


class ExitCode(IntEnum):
    """Stable CLI exit codes (precedence: 2 > 3 > 1 > 0)."""

    SUCCESS = 0
    OPERATIONAL_ERROR = 1
    USAGE_OR_SCHEMA_ERROR = 2
    CONFIG_OR_SOURCE_ERROR = 3


class DeclarationForm(str, Enum):
    DOTTED = "dotted"
    NESTED = "nested"


class InputClassification(str, Enum):
    CANDIDATE_SEMVER = "candidate_semver"
    CANDIDATE_CUSTOM_REGEX = "candidate_custom_regex"
    SKIPPED_BY_ANNOTATION = "skipped_by_annotation"
    NO_REF = "no_ref"
    COMMIT_PIN = "commit_pin"
    BRANCH_OR_NON_SEMVER = "branch_or_non_semver"
    UNSUPPORTED_URL_FORM = "unsupported_url_form"
    DYNAMIC_URL = "dynamic_url"


class AnnotationKind(str, Enum):
    SKIP = "skip"
    VERSION_REGEX = "version_regex"


class LockCorroborationStatus(str, Enum):
    NOT_APPLICABLE = "not_applicable"
    MATCHED = "matched"
    MISSING_LOCK_FILE = "missing_lock_file"
    MALFORMED_LOCK = "malformed_lock"
    MISSING_NODE = "missing_node"
    STALE_REF = "stale_ref"
    REPO_MISMATCH = "repo_mismatch"


class PlanMode(str, Enum):
    PLAN = "plan"
    APPLY = "apply"


class PlanStatus(str, Enum):
    UPDATE_PLANNED = "update_planned"
    UPDATED = "updated"
    UP_TO_DATE = "up_to_date"
    SKIPPED_BY_ANNOTATION = "skipped_by_annotation"
    NO_REF = "no_ref"
    COMMIT_PIN = "commit_pin"
    BRANCH_OR_NON_SEMVER = "branch_or_non_semver"
    UNSUPPORTED_URL_FORM = "unsupported_url_form"
    DYNAMIC_URL = "dynamic_url"
    NO_STABLE_RELEASES = "no_stable_releases"
    CURRENT_NEWER_THAN_LATEST = "current_newer_than_latest"
    BRANCH_REF_DETECTED = "branch_ref_detected"
    AMBIGUOUS_REF_COLLISION = "ambiguous_ref_collision"
    CURRENT_REF_MISSING = "current_ref_missing"
    TARGET_REF_MISSING = "target_ref_missing"
    TARGET_REF_COLLISION = "target_ref_collision"
    ERROR = "error"


class ErrorCode(str, Enum):
    ANNOTATION_ERROR = "annotation_error"
    DISCOVERY_ERROR = "discovery_error"
    API_ERROR = "api_error"
    SCHEMA_ERROR = "schema_error"
    EDIT_CONFLICT = "edit_conflict"
    IO_ERROR = "io_error"


@dataclass(frozen=True)
class ByteSpan:
    start_byte: int
    end_byte: int
    start_line: int
    start_col: int


@dataclass(frozen=True)
class GitHubRefInfo:
    owner: str
    repo: str
    ref: str | None = None
    query: str | None = None
    subdir: str | None = None


@dataclass(frozen=True)
class Annotation:
    kind: AnnotationKind
    line: int
    pattern: str | None = None


@dataclass(frozen=True)
class LockCorroboration:
    status: LockCorroborationStatus
    locked_rev: str | None = None
    original_owner: str | None = None
    original_repo: str | None = None
    original_ref: str | None = None


@dataclass(frozen=True)
class InputRecord:
    name: str
    declaration_form: DeclarationForm
    is_flake: bool
    url_literal: str | None
    binding_span: ByteSpan
    url_span: ByteSpan
    classification: InputClassification
    lock_corroboration: LockCorroboration
    ref_span: ByteSpan | None = None
    github: GitHubRefInfo | None = None
    annotation: Annotation | None = None


@dataclass(frozen=True)
class PlanError:
    code: ErrorCode
    message: str
    input_name: str | None = None
    line: int | None = None


@dataclass(frozen=True)
class InventoryReport:
    flake_path: str
    flake_sha256: str | None
    inputs: list[InputRecord] = field(default_factory=list)
    errors: list[PlanError] = field(default_factory=list)
    schema_version: str = SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        return _enum_to_value(asdict(self))


@dataclass(frozen=True)
class ReleaseCandidate:
    tag_name: str
    version: str
    major: int
    minor: int
    patch: int
    build_metadata: str | None = None
    release_id: int | None = None
    html_url: str | None = None
    published_at: str | None = None


@dataclass(frozen=True)
class PlanEntry:
    input_name: str
    status: PlanStatus
    reason: str
    current_ref: str | None = None
    target_ref: str | None = None
    error_code: ErrorCode | None = None
    selected_candidate: ReleaseCandidate | None = None
    edit_span: ByteSpan | None = None


@dataclass(frozen=True)
class PlanSummary:
    total: int
    updates: int
    up_to_date: int
    skipped: int
    errors: int


@dataclass(frozen=True)
class PlanReport:
    mode: PlanMode
    flake_path: str
    flake_sha256: str | None
    summary: PlanSummary
    entries: list[PlanEntry] = field(default_factory=list)
    errors: list[PlanError] = field(default_factory=list)
    schema_version: str = SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        return _enum_to_value(asdict(self))


def _check_span(span: ByteSpan, label: str) -> None:
    if span.start_byte < 0 or span.end_byte <= span.start_byte:
        raise ContractViolationError(
            f"{label}: invalid byte span [{span.start_byte}, {span.end_byte})"
        )
    if span.start_line < 1 or span.start_col < 1:
        raise ContractViolationError(
            f"{label}: line/col must be >= 1, got ({span.start_line}, {span.start_col})"
        )


def validate_inventory(report: InventoryReport) -> None:
    """Validate cross-record invariants for an InventoryReport."""
    seen: set[str] = set()
    for item in report.inputs:
        if item.name in seen:
            raise ContractViolationError(f"duplicate input name: {item.name}")
        seen.add(item.name)
        _check_span(item.binding_span, f"{item.name}.binding_span")
        _check_span(item.url_span, f"{item.name}.url_span")
        if item.ref_span is not None:
            _check_span(item.ref_span, f"{item.name}.ref_span")
        if item.annotation is not None:
            if (
                item.annotation.kind == AnnotationKind.SKIP
                and item.annotation.pattern is not None
            ):
                raise ContractViolationError(
                    f"{item.name}: skip annotation must not set pattern"
                )
            if (
                item.annotation.kind == AnnotationKind.VERSION_REGEX
                and not item.annotation.pattern
            ):
                raise ContractViolationError(
                    f"{item.name}: version_regex requires pattern"
                )
        if item.classification in (
            InputClassification.CANDIDATE_SEMVER,
            InputClassification.CANDIDATE_CUSTOM_REGEX,
        ):
            if item.github is None or item.ref_span is None:
                raise ContractViolationError(
                    f"{item.name}: candidate classification requires github metadata and ref_span"
                )
        if item.classification == InputClassification.CANDIDATE_CUSTOM_REGEX:
            if (
                item.annotation is None
                or item.annotation.kind != AnnotationKind.VERSION_REGEX
            ):
                raise ContractViolationError(
                    f"{item.name}: candidate_custom_regex requires version_regex annotation"
                )


def validate_plan(report: PlanReport) -> None:
    """Validate cross-record invariants for a PlanReport."""
    seen: set[str] = set()
    updates = 0
    up_to_date = 0
    skipped = 0
    entry_errors = 0
    edit_spans: list[tuple[int, int, str]] = []

    for entry in report.entries:
        if entry.input_name in seen:
            raise ContractViolationError(f"duplicate plan entry: {entry.input_name}")
        seen.add(entry.input_name)

        if entry.status in (PlanStatus.UPDATE_PLANNED, PlanStatus.UPDATED):
            updates += 1
            if (
                not entry.current_ref
                or not entry.target_ref
                or entry.selected_candidate is None
                or entry.edit_span is None
            ):
                raise ContractViolationError(
                    f"{entry.input_name}: {entry.status.value} requires current_ref, "
                    "target_ref, selected_candidate, and edit_span"
                )
            if entry.error_code is not None:
                raise ContractViolationError(
                    f"{entry.input_name}: {entry.status.value} must not set error_code"
                )
            if not SAFE_REF_RE.fullmatch(entry.target_ref):
                raise ContractViolationError(
                    f"{entry.input_name}: unsafe target_ref {entry.target_ref!r}"
                )
            cand = entry.selected_candidate
            if cand.tag_name != entry.target_ref:
                raise ContractViolationError(
                    f"{entry.input_name}: target_ref {entry.target_ref!r} != "
                    f"candidate.tag_name {cand.tag_name!r}"
                )
            expected_ver = f"{cand.major}.{cand.minor}.{cand.patch}"
            if cand.build_metadata:
                expected_ver = f"{expected_ver}+{cand.build_metadata}"
            if cand.version != expected_ver:
                raise ContractViolationError(
                    f"{entry.input_name}: candidate.version {cand.version!r} != {expected_ver!r}"
                )
            _check_span(entry.edit_span, f"{entry.input_name}.edit_span")
            edit_spans.append(
                (entry.edit_span.start_byte, entry.edit_span.end_byte, entry.input_name)
            )
        elif entry.status == PlanStatus.UP_TO_DATE:
            up_to_date += 1
            if entry.edit_span is not None or entry.error_code is not None:
                raise ContractViolationError(
                    f"{entry.input_name}: up_to_date cannot have edit_span/error_code"
                )
        elif entry.status == PlanStatus.ERROR:
            entry_errors += 1
            if entry.error_code is None or entry.edit_span is not None:
                raise ContractViolationError(
                    f"{entry.input_name}: error requires error_code and null edit_span"
                )
        else:
            skipped += 1
            if entry.edit_span is not None or entry.error_code is not None:
                raise ContractViolationError(
                    f"{entry.input_name}: {entry.status.value} cannot have edit_span/error_code"
                )

    edit_spans.sort()
    for prev, curr in zip(edit_spans, edit_spans[1:], strict=False):
        if curr[0] < prev[1]:
            raise ContractViolationError(
                f"overlapping edit spans between {prev[2]} and {curr[2]}"
            )

    if report.summary.total != len(report.entries):
        raise ContractViolationError("summary.total does not match len(entries)")
    if report.summary.updates != updates:
        raise ContractViolationError("summary.updates does not match update entries")
    if report.summary.up_to_date != up_to_date:
        raise ContractViolationError(
            "summary.up_to_date does not match up_to_date entries"
        )
    if report.summary.skipped != skipped:
        raise ContractViolationError("summary.skipped does not match skipped entries")
    if report.summary.errors < entry_errors or report.summary.errors != max(
        entry_errors, len(report.errors)
    ):
        if report.summary.errors != len(report.errors):
            raise ContractViolationError("summary.errors does not match len(errors)")
    if entry_errors > 0 and len(report.errors) < entry_errors:
        raise ContractViolationError(
            "error entries present without matching errors[] records"
        )


def _enum_to_value(obj: Any) -> Any:
    if isinstance(obj, Enum):
        return obj.value
    if isinstance(obj, dict):
        return {k: _enum_to_value(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [_enum_to_value(v) for v in obj]
    return obj
