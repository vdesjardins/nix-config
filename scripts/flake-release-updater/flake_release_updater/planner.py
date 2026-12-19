"""Pure update plan builder and deterministic JSON/human formatters (nix-dsm.5).

Joins structural discovery (``InventoryReport``), adjacent ``# nix-update:``
annotations, and read-only GitHub release resolutions (``ResolutionResult``)
into a validated, deterministic ``PlanReport``.

Dry-run planning (``PlanMode.PLAN``) never modifies ``flake.nix``, never
modifies ``flake.lock``, and never invokes ``nix flake update``. Read-only
remote GitHub API requests are performed only by the caller-supplied resolver
for eligible candidate inputs when discovery and annotation validation succeed
with zero errors.
"""

from __future__ import annotations

import json
import os
import re
import stat
from collections.abc import Sequence
from pathlib import Path

from .annotations import apply_annotations
from .discovery import discover_flake_source
from .github_resolver import GitHubReleaseResolver, ResolutionResult
from .models import (
    SCHEMA_VERSION,
    ContractViolationError,
    ErrorCode,
    ExitCode,
    InputClassification,
    InputRecord,
    InventoryReport,
    PlanEntry,
    PlanError,
    PlanMode,
    PlanReport,
    PlanStatus,
    PlanSummary,
    validate_inventory,
    validate_plan,
)

SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")

_CANDIDATE_CLASSIFICATIONS = frozenset(
    {
        InputClassification.CANDIDATE_SEMVER,
        InputClassification.CANDIDATE_CUSTOM_REGEX,
    }
)

_STATIC_NON_CANDIDATE_STATUS: dict[InputClassification, tuple[PlanStatus, str]] = {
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

_ERROR_EXIT_CODE: dict[ErrorCode, ExitCode] = {
    ErrorCode.SCHEMA_ERROR: ExitCode.USAGE_OR_SCHEMA_ERROR,
    ErrorCode.ANNOTATION_ERROR: ExitCode.CONFIG_OR_SOURCE_ERROR,
    ErrorCode.DISCOVERY_ERROR: ExitCode.CONFIG_OR_SOURCE_ERROR,
    ErrorCode.API_ERROR: ExitCode.OPERATIONAL_ERROR,
    ErrorCode.EDIT_CONFLICT: ExitCode.OPERATIONAL_ERROR,
    ErrorCode.IO_ERROR: ExitCode.OPERATIONAL_ERROR,
}

# Exit-code precedence per spec: 2 > 3 > 1 > 0
_EXIT_CODE_PRECEDENCE: dict[ExitCode, int] = {
    ExitCode.SUCCESS: 0,
    ExitCode.OPERATIONAL_ERROR: 1,
    ExitCode.CONFIG_OR_SOURCE_ERROR: 2,
    ExitCode.USAGE_OR_SCHEMA_ERROR: 3,
}


def read_regular_file(path: Path) -> tuple[bytes, os.stat_result]:
    """Read a regular file without following symlinks or blocking on FIFOs."""
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    fd = os.open(path, flags)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise OSError(f"{path} is not a regular file")
        chunks: list[bytes] = []
        while True:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            chunks.append(chunk)
        return b"".join(chunks), st
    finally:
        os.close(fd)


def _dedupe_and_sort_errors(errors: Sequence[PlanError]) -> list[PlanError]:
    """Deduplicate identical PlanErrors and sort deterministically."""
    seen: set[PlanError] = set()
    unique: list[PlanError] = []
    for err in errors:
        if err not in seen:
            seen.add(err)
            unique.append(err)
    return sorted(
        unique,
        key=lambda err: (
            err.line or 0,
            err.input_name or "",
            err.code.value,
            err.message,
        ),
    )


def sort_errors(errors: Sequence[PlanError]) -> list[PlanError]:
    """Return deduplicated errors sorted deterministically by (line, input_name, code, message)."""
    return _dedupe_and_sort_errors(errors)


def compute_errors_exit_code(errors: Sequence[PlanError]) -> ExitCode:
    """Compute the CLI exit code for a sequence of errors (precedence: 2 > 3 > 1 > 0)."""
    best = ExitCode.SUCCESS
    for err in errors:
        candidate = _ERROR_EXIT_CODE.get(err.code, ExitCode.OPERATIONAL_ERROR)
        if _EXIT_CODE_PRECEDENCE[candidate] > _EXIT_CODE_PRECEDENCE[best]:
            best = candidate
    return best


def compute_exit_code(report: PlanReport) -> ExitCode:
    """Compute the CLI exit code for a PlanReport (precedence: 2 > 3 > 1 > 0)."""
    return compute_errors_exit_code(report.errors)


def _summarize(
    entries: Sequence[PlanEntry], errors: Sequence[PlanError]
) -> PlanSummary:
    updates = 0
    up_to_date = 0
    skipped = 0
    for entry in entries:
        if entry.status in (PlanStatus.UPDATE_PLANNED, PlanStatus.UPDATED):
            updates += 1
        elif entry.status == PlanStatus.UP_TO_DATE:
            up_to_date += 1
        elif entry.status != PlanStatus.ERROR:
            skipped += 1
    return PlanSummary(
        total=len(entries),
        updates=updates,
        up_to_date=up_to_date,
        skipped=skipped,
        errors=len(errors),
    )


def validate_plan_wire_contract(report: PlanReport) -> None:
    """Enforce wire-schema and error-correspondence invariants beyond models.validate_plan."""
    validate_plan(report)

    if report.schema_version != SCHEMA_VERSION:
        raise ContractViolationError(
            f"unsupported schema_version {report.schema_version!r}, expected {SCHEMA_VERSION!r}"
        )
    if not report.flake_path:
        raise ContractViolationError("flake_path must be non-empty")
    if report.flake_sha256 is not None and not SHA256_HEX_RE.fullmatch(
        report.flake_sha256
    ):
        raise ContractViolationError(
            f"invalid flake_sha256 digest: {report.flake_sha256!r}"
        )
    for err in report.errors:
        if not err.message:
            raise ContractViolationError("PlanError.message must be non-empty")

    if report.mode == PlanMode.PLAN:
        for entry in report.entries:
            if entry.status == PlanStatus.UPDATED:
                raise ContractViolationError(
                    f"{entry.input_name}: PlanMode.PLAN cannot contain UPDATED status"
                )

    # Require (input_name, error_code) correspondence for every ERROR entry.
    error_pairs = {(err.input_name, err.code) for err in report.errors}
    for entry in report.entries:
        if entry.status == PlanStatus.ERROR:
            if (entry.input_name, entry.error_code) not in error_pairs:
                raise ContractViolationError(
                    f"{entry.input_name}: error entry ({entry.error_code}) has no matching "
                    "PlanError record in errors[]"
                )


def build_plan(
    inventory: InventoryReport,
    resolutions: Sequence[ResolutionResult],
    *,
    mode: PlanMode = PlanMode.PLAN,
) -> PlanReport:
    """Build a validated, deterministic PlanReport from discovery and resolution outputs.

    - Pure function: performs no filesystem I/O and no network calls.
    - Preserves all pre-existing inventory errors (fail-closed).
    - When ``inventory.errors`` is non-empty and ``resolutions`` is empty, emits
      a deterministic disposition for every discovered input without remote I/O.
    - Requires a 1-to-1 mapping between discovered inputs and resolutions when
      ``inventory.errors`` is empty; missing, duplicate, or unknown resolution
      records raise ``ContractViolationError``.
    - Enforces candidate eligibility and ref consistency before attaching
      ``edit_span`` (``InputRecord.ref_span``).
    """
    validate_inventory(inventory)

    errors: list[PlanError] = list(inventory.errors)
    entries: list[PlanEntry] = []

    inputs_by_name: dict[str, InputRecord] = {
        rec.name: rec for rec in sorted(inventory.inputs, key=lambda r: r.name)
    }

    if inventory.errors and not resolutions:
        sorted_inv_errors = _dedupe_and_sort_errors(inventory.errors)
        first_global_err = sorted_inv_errors[0]
        first_error_by_input: dict[str, PlanError] = {}
        for err in sorted_inv_errors:
            if err.input_name and err.input_name not in first_error_by_input:
                first_error_by_input[err.input_name] = err

        for name, record in inputs_by_name.items():
            current_ref = record.github.ref if record.github is not None else None
            matched_err = first_error_by_input.get(name)
            if matched_err is not None:
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=PlanStatus.ERROR,
                        reason=matched_err.message,
                        current_ref=current_ref,
                        error_code=matched_err.code,
                    )
                )
            elif record.classification in _STATIC_NON_CANDIDATE_STATUS:
                status, reason = _STATIC_NON_CANDIDATE_STATUS[record.classification]
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=status,
                        reason=reason,
                        current_ref=current_ref,
                    )
                )
            else:
                blocked_err = PlanError(
                    code=first_global_err.code,
                    message="resolution suppressed due to pre-existing inventory errors",
                    input_name=name,
                    line=record.binding_span.start_line,
                )
                errors.append(blocked_err)
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=PlanStatus.ERROR,
                        reason=blocked_err.message,
                        current_ref=current_ref,
                        error_code=blocked_err.code,
                    )
                )
    else:
        resolutions_by_name: dict[str, ResolutionResult] = {}
        for res in resolutions:
            if res.input_name in resolutions_by_name:
                raise ContractViolationError(
                    f"duplicate resolution result for input {res.input_name!r}"
                )
            if res.input_name not in inputs_by_name:
                raise ContractViolationError(
                    f"resolution result references unknown input {res.input_name!r}"
                )
            if res.status != PlanStatus.ERROR and res.error is not None:
                raise ContractViolationError(
                    f"{res.input_name}: non-error status {res.status.value!r} cannot carry error"
                )
            resolutions_by_name[res.input_name] = res

        missing = sorted(set(inputs_by_name) - set(resolutions_by_name))
        if missing:
            raise ContractViolationError(
                f"missing resolution results for discovered inputs: {', '.join(missing)}"
            )

        for name, record in inputs_by_name.items():
            res = resolutions_by_name[name]
            current_ref = (
                res.current_ref
                if res.current_ref is not None
                else (record.github.ref if record.github is not None else None)
            )

            if res.status in (PlanStatus.UPDATE_PLANNED, PlanStatus.UPDATED):
                if record.classification not in _CANDIDATE_CLASSIFICATIONS:
                    raise ContractViolationError(
                        f"{name}: cannot plan update for non-candidate classification "
                        f"{record.classification.value!r}"
                    )
                if record.ref_span is None or record.github is None:
                    raise ContractViolationError(
                        f"{name}: {res.status.value} requires github metadata and ref_span"
                    )
                if record.github.ref != current_ref:
                    raise ContractViolationError(
                        f"{name}: resolution current_ref {current_ref!r} does not match "
                        f"discovered ref {record.github.ref!r}"
                    )
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=res.status,
                        reason=res.reason,
                        current_ref=current_ref,
                        target_ref=res.target_ref,
                        selected_candidate=res.selected_candidate,
                        edit_span=record.ref_span,
                    )
                )
            elif res.status == PlanStatus.ERROR:
                err = res.error or PlanError(
                    code=ErrorCode.API_ERROR,
                    message=res.reason or f"resolution error for {name}",
                    input_name=name,
                    line=record.binding_span.start_line,
                )
                if err.input_name != name:
                    raise ContractViolationError(
                        f"{name}: resolution error input_name {err.input_name!r} mismatch"
                    )
                errors.append(err)
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=PlanStatus.ERROR,
                        reason=res.reason,
                        current_ref=current_ref,
                        error_code=err.code,
                    )
                )
            else:
                entries.append(
                    PlanEntry(
                        input_name=name,
                        status=res.status,
                        reason=res.reason,
                        current_ref=current_ref,
                    )
                )

    sorted_errors = _dedupe_and_sort_errors(errors)
    summary = _summarize(entries, sorted_errors)
    report = PlanReport(
        mode=mode,
        flake_path=inventory.flake_path,
        flake_sha256=inventory.flake_sha256,
        summary=summary,
        entries=entries,
        errors=sorted_errors,
    )
    validate_plan_wire_contract(report)
    return report


def discover_and_annotate(
    flake_path: str | Path,
    *,
    lock_path: str | Path | None = None,
    grammar_path: str | Path | None = None,
) -> InventoryReport:
    """Read ``flake.nix`` safely from disk, run structural discovery, and apply annotations.

    Never modifies any file on disk, never follows symlinks, and never blocks on
    non-regular files (such as FIFOs). Rejects source/lock path aliasing.
    """
    path = Path(flake_path)
    resolved_lock = (
        Path(lock_path) if lock_path is not None else path.parent / "flake.lock"
    )

    if path.resolve(strict=False) == resolved_lock.resolve(strict=False):
        return InventoryReport(
            flake_path=str(path),
            flake_sha256=None,
            inputs=[],
            errors=[
                PlanError(
                    code=ErrorCode.IO_ERROR,
                    message=f"flake_path and lock_path must not alias: {path}",
                )
            ],
        )

    try:
        source, _st = read_regular_file(path)
    except OSError as exc:
        return InventoryReport(
            flake_path=str(path),
            flake_sha256=None,
            inputs=[],
            errors=[
                PlanError(
                    code=ErrorCode.IO_ERROR,
                    message=f"failed to read {path}: {exc}",
                )
            ],
        )

    inventory = discover_flake_source(
        source,
        flake_path=str(path),
        lock_path=resolved_lock,
        grammar_path=grammar_path,
    )
    if inventory.flake_sha256 is not None:
        inventory = apply_annotations(inventory, source, grammar_path=grammar_path)
    return inventory


def plan_flake_updates(
    flake_path: str | Path,
    *,
    resolver: GitHubReleaseResolver | None = None,
    lock_path: str | Path | None = None,
    grammar_path: str | Path | None = None,
) -> tuple[PlanReport, InventoryReport]:
    """Run read-only discovery, annotation validation, resolution, and planning.

    Dry-run safe: never modifies ``flake.nix`` or ``flake.lock`` and never runs
    ``nix flake update``. Read-only GitHub API calls are made only via
    ``resolver`` when discovery and annotation validation succeed with zero
    errors.
    """
    inventory = discover_and_annotate(
        flake_path,
        lock_path=lock_path,
        grammar_path=grammar_path,
    )
    if inventory.errors:
        resolutions: list[ResolutionResult] = []
    else:
        active_resolver = resolver if resolver is not None else GitHubReleaseResolver()
        resolutions = active_resolver.resolve_inventory(inventory)
    plan = build_plan(inventory, resolutions, mode=PlanMode.PLAN)
    return plan, inventory


def format_plan_json(report: PlanReport, *, indent: int | None = 2) -> str:
    """Serialize a validated PlanReport to deterministic versioned JSON."""
    validate_plan_wire_contract(report)
    return json.dumps(report.to_dict(), indent=indent, ensure_ascii=False) + "\n"


def format_plan_human(report: PlanReport) -> str:
    """Format a PlanReport into a deterministic, concise human-readable summary."""
    validate_plan_wire_contract(report)
    lines: list[str] = [
        f"Flake Release Update ({report.mode.value}): {report.flake_path}",
        (
            f"Summary: total={report.summary.total} "
            f"updates={report.summary.updates} "
            f"up_to_date={report.summary.up_to_date} "
            f"skipped={report.summary.skipped} "
            f"errors={report.summary.errors}"
        ),
    ]
    if report.mode == PlanMode.PLAN:
        lines.append("Dry-run: no source or lock files were modified.")

    if report.entries:
        lines.append("")
        lines.append("Inputs:")
        for entry in report.entries:
            if entry.status in (PlanStatus.UPDATE_PLANNED, PlanStatus.UPDATED):
                ref_part = f" {entry.current_ref} -> {entry.target_ref}"
            elif entry.current_ref:
                ref_part = f" ({entry.current_ref})"
            else:
                ref_part = ""
            lines.append(
                f"  - {entry.input_name}: [{entry.status.value}]{ref_part} - {entry.reason}"
            )

    if report.errors:
        lines.append("")
        lines.append("Errors:")
        for err in report.errors:
            loc_parts: list[str] = []
            if err.input_name:
                loc_parts.append(f"input={err.input_name}")
            if err.line is not None:
                loc_parts.append(f"line={err.line}")
            loc = f" ({', '.join(loc_parts)})" if loc_parts else ""
            lines.append(f"  - [{err.code.value}]{loc}: {err.message}")

    return "\n".join(lines) + "\n"
