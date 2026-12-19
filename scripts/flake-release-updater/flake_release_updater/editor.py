"""Transactional byte-span source editor for ``flake.nix`` (nix-dsm.5).

Applies only validated literal ref spans from a fresh discovery/resolution pass,
preserving all unrelated bytes, URL query suffixes, comments, ordering, and
formatting.

Guarantees:
- Fresh policy enforcement: ``apply_flake_updates`` is the supported public
  apply API and always runs fresh discovery, annotation validation, and remote
  release resolution before editing. Stale serialized plans are never blindly
  replayed.
- Original-CST span binding: every edit span is bound to the exact ``ref_span``
  (byte offsets + line/column), ``current_ref``, and candidate classification
  derived from the original buffer's CST.
- No partial edits: any pre-existing error, span conflict (reversed,
  out-of-bounds, overlapping, misattributed), concurrent modification, or
  post-edit CST parse failure aborts before writing.
- Safe regular-file I/O: rejects symlinks (``O_NOFOLLOW``) and non-regular
  files (e.g. FIFOs via ``O_NONBLOCK`` + ``fstat``), stages to a restrictive
  same-directory temporary file, applies ``fchmod`` + ``fsync``, rechecks
  destination identity/mode/digest immediately before ``os.replace``, and
  fsyncs the parent directory.
- Cancellation/interruption safety: temporary files are cleaned up on
  ``BaseException`` (including ``KeyboardInterrupt``) and unlink failures are
  surfaced without masking the primary error. Note that uncatchable process
  termination (e.g. ``SIGKILL``) cannot guarantee temp-file cleanup.
- Never modifies ``flake.lock`` and never invokes ``nix flake update``.
"""

from __future__ import annotations

import hashlib
import os
import stat
import tempfile
from dataclasses import replace
from pathlib import Path

from .annotations import apply_annotations
from .discovery import discover_flake_source
from .github_resolver import GitHubReleaseResolver
from .models import (
    SAFE_REF_RE,
    ContractViolationError,
    ErrorCode,
    InputClassification,
    InventoryReport,
    PlanEntry,
    PlanError,
    PlanMode,
    PlanReport,
    PlanStatus,
)
from .planner import (
    SHA256_HEX_RE,
    _summarize,
    plan_flake_updates,
    read_regular_file,
    sort_errors,
    validate_plan_wire_contract,
)

_CANDIDATE_CLASSIFICATIONS = frozenset(
    {
        InputClassification.CANDIDATE_SEMVER,
        InputClassification.CANDIDATE_CUSTOM_REGEX,
    }
)


class EditConflictError(ValueError):
    """Raised when a planned edit cannot be safely applied to source bytes."""

    def __init__(
        self,
        message: str,
        *,
        input_name: str | None = None,
        line: int | None = None,
    ) -> None:
        super().__init__(message)
        self.input_name = input_name
        self.line = line


def _check_span_conflicts(plan: PlanReport, source_len: int | None = None) -> None:
    """Classify reversed, out-of-bounds, invalid-coord, and overlapping spans as EditConflictError."""
    planned: list[tuple[int, int, PlanEntry]] = []
    for entry in plan.entries:
        if entry.status != PlanStatus.UPDATE_PLANNED:
            continue
        span = entry.edit_span
        if span is None:
            raise EditConflictError(
                f"{entry.input_name}: missing edit_span",
                input_name=entry.input_name,
            )
        if span.start_byte < 0 or span.end_byte <= span.start_byte:
            raise EditConflictError(
                f"{entry.input_name}: reversed or empty edit_span "
                f"[{span.start_byte}, {span.end_byte})",
                input_name=entry.input_name,
                line=span.start_line if span.start_line >= 1 else None,
            )
        if span.start_line < 1 or span.start_col < 1:
            raise EditConflictError(
                f"{entry.input_name}: invalid edit_span coordinates "
                f"({span.start_line}, {span.start_col})",
                input_name=entry.input_name,
            )
        if source_len is not None and span.end_byte > source_len:
            raise EditConflictError(
                f"{entry.input_name}: edit_span [{span.start_byte}, {span.end_byte}) "
                f"out of bounds for source length {source_len}",
                input_name=entry.input_name,
                line=span.start_line,
            )
        planned.append((span.start_byte, span.end_byte, entry))

    planned.sort(key=lambda item: (item[0], item[1]))
    for prev, curr in zip(planned, planned[1:], strict=False):
        if curr[0] < prev[1]:
            raise EditConflictError(
                f"overlapping edit spans between {prev[2].input_name!r} and {curr[2].input_name!r}",
                input_name=curr[2].input_name,
                line=curr[2].edit_span.start_line if curr[2].edit_span else None,
            )


def _derive_original_inventory(
    source: bytes,
    flake_path: str,
    *,
    grammar_path: str | Path | None,
) -> InventoryReport:
    """Parse and annotate the exact original buffer so spans bind to the real CST."""
    orig = discover_flake_source(
        source,
        flake_path=flake_path,
        lock_path=None,
        grammar_path=grammar_path,
    )
    if orig.flake_sha256 is not None:
        orig = apply_annotations(orig, source, grammar_path=grammar_path)
    if orig.errors:
        first = orig.errors[0]
        raise EditConflictError(
            f"original source CST/annotation validation failed: [{first.code.value}] {first.message}",
            input_name=first.input_name,
            line=first.line,
        )
    return orig


def _verify_reparsed_source(
    new_source: bytes,
    plan: PlanReport,
    planned_entries: list[PlanEntry],
    *,
    orig_inventory: InventoryReport,
    grammar_path: str | Path | None,
) -> None:
    """Reparse the proposed buffer with tree-sitter-nix and verify semantic invariants."""
    reparsed = discover_flake_source(
        new_source,
        flake_path=plan.flake_path,
        lock_path=None,
        grammar_path=grammar_path,
    )
    if reparsed.flake_sha256 is not None:
        reparsed = apply_annotations(reparsed, new_source, grammar_path=grammar_path)

    if reparsed.errors:
        first = reparsed.errors[0]
        raise EditConflictError(
            f"post-edit CST verification failed: [{first.code.value}] {first.message}",
            input_name=first.input_name,
            line=first.line,
        )

    orig_by_name = {rec.name: rec for rec in orig_inventory.inputs}
    reparsed_by_name = {rec.name: rec for rec in reparsed.inputs}
    edited_names = {entry.input_name for entry in planned_entries}

    if set(orig_by_name) != set(reparsed_by_name):
        raise EditConflictError(
            "post-edit verification failed: discovered input set changed unexpectedly"
        )

    for entry in planned_entries:
        rec = reparsed_by_name.get(entry.input_name)
        if rec is None or rec.github is None:
            raise EditConflictError(
                f"post-edit verification failed: input {entry.input_name!r} missing GitHub metadata",
                input_name=entry.input_name,
                line=entry.edit_span.start_line if entry.edit_span else None,
            )
        if rec.github.ref != entry.target_ref:
            raise EditConflictError(
                f"post-edit verification failed: input {entry.input_name!r} did not resolve "
                "to the intended target ref",
                input_name=entry.input_name,
                line=entry.edit_span.start_line if entry.edit_span else None,
            )

    for name, orig in orig_by_name.items():
        updated = reparsed_by_name[name]
        if name in edited_names:
            if orig.github is None or updated.github is None:
                raise EditConflictError(
                    f"post-edit verification failed: {name!r} lost GitHub metadata",
                    input_name=name,
                )
            if (
                orig.github.owner != updated.github.owner
                or orig.github.repo != updated.github.repo
                or orig.github.query != updated.github.query
                or orig.github.subdir != updated.github.subdir
                or orig.declaration_form != updated.declaration_form
                or orig.is_flake != updated.is_flake
                or orig.annotation != updated.annotation
            ):
                raise EditConflictError(
                    f"post-edit verification failed: {name!r} altered unrelated URL/metadata",
                    input_name=name,
                )
        else:
            if (
                orig.url_literal != updated.url_literal
                or orig.github != updated.github
                or orig.classification != updated.classification
                or orig.declaration_form != updated.declaration_form
                or orig.is_flake != updated.is_flake
                or orig.annotation != updated.annotation
            ):
                raise EditConflictError(
                    f"post-edit verification failed: unedited input {name!r} changed",
                    input_name=name,
                )


def apply_edits_in_memory(
    source: bytes,
    plan: PlanReport,
    *,
    expected_sha256: str | None = None,
    inventory: InventoryReport | None = None,
    grammar_path: str | Path | None = None,
) -> bytes:
    """Validate all planned edits against the original CST and return new bytes in memory.

    Pure function: never touches the filesystem. Raises ``EditConflictError`` on
    any digest mismatch, pre-existing error, malformed/overlapping/misattributed
    span, non-candidate input, literal content mismatch, or post-edit CST
    verification failure. Never leaks raw source bytes in error messages.
    """
    _check_span_conflicts(plan, source_len=len(source))
    validate_plan_wire_contract(plan)

    if plan.mode != PlanMode.PLAN:
        raise EditConflictError(
            f"cannot apply report with mode {plan.mode.value!r}; expected 'plan'"
        )

    if plan.errors or any(e.status == PlanStatus.ERROR for e in plan.entries):
        raise EditConflictError("cannot apply plan containing unresolved errors")

    if any(e.status == PlanStatus.UPDATED for e in plan.entries):
        raise EditConflictError(
            "cannot replay report containing already-updated entries"
        )

    if plan.flake_sha256 is None:
        raise EditConflictError(
            "plan has no flake_sha256 digest; cannot verify source freshness"
        )

    actual_sha = hashlib.sha256(source).hexdigest()
    if actual_sha != plan.flake_sha256:
        raise EditConflictError(
            f"source SHA-256 mismatch: expected {plan.flake_sha256}, found {actual_sha}"
        )
    if expected_sha256 is not None and actual_sha != expected_sha256:
        raise EditConflictError(
            f"expected SHA-256 mismatch: expected {expected_sha256}, found {actual_sha}"
        )

    planned_entries = [e for e in plan.entries if e.status == PlanStatus.UPDATE_PLANNED]
    if not planned_entries:
        return source

    # Always bind spans to the exact original CST derived from `source`.
    orig_inventory = _derive_original_inventory(
        source,
        plan.flake_path,
        grammar_path=grammar_path,
    )
    orig_by_name = {rec.name: rec for rec in orig_inventory.inputs}

    validated_edits: list[tuple[int, int, bytes, PlanEntry]] = []
    for entry in planned_entries:
        span = entry.edit_span
        assert span is not None  # already verified by _check_span_conflicts

        orig_rec = orig_by_name.get(entry.input_name)
        if orig_rec is None:
            raise EditConflictError(
                f"{entry.input_name}: input not found in original flake CST",
                input_name=entry.input_name,
                line=span.start_line,
            )
        if orig_rec.classification not in _CANDIDATE_CLASSIFICATIONS:
            raise EditConflictError(
                f"{entry.input_name}: input classification {orig_rec.classification.value!r} "
                "is not eligible for ref editing",
                input_name=entry.input_name,
                line=span.start_line,
            )
        if orig_rec.ref_span != span:
            raise EditConflictError(
                f"{entry.input_name}: edit_span [{span.start_byte}, {span.end_byte}) "
                f"at ({span.start_line}, {span.start_col}) does not match original CST ref_span",
                input_name=entry.input_name,
                line=span.start_line,
            )
        if orig_rec.github is None or orig_rec.github.ref != entry.current_ref:
            raise EditConflictError(
                f"{entry.input_name}: planned current_ref does not match original CST ref",
                input_name=entry.input_name,
                line=span.start_line,
            )
        if (
            not entry.current_ref
            or not entry.target_ref
            or not SAFE_REF_RE.fullmatch(entry.target_ref)
        ):
            raise EditConflictError(
                f"{entry.input_name}: invalid or unsafe target_ref",
                input_name=entry.input_name,
                line=span.start_line,
            )

        expected_bytes = entry.current_ref.encode("utf-8")
        actual_bytes = source[span.start_byte : span.end_byte]
        if actual_bytes != expected_bytes:
            # Never interpolate raw source bytes into diagnostics (avoids secret leakage).
            raise EditConflictError(
                f"{entry.input_name}: literal source bytes at "
                f"[{span.start_byte}, {span.end_byte}) do not match expected current_ref",
                input_name=entry.input_name,
                line=span.start_line,
            )

        validated_edits.append(
            (span.start_byte, span.end_byte, entry.target_ref.encode("utf-8"), entry)
        )

    validated_edits.sort(key=lambda item: (item[0], item[1]))
    parts: list[bytes] = []
    cursor = 0
    for start_byte, end_byte, replacement, _entry in validated_edits:
        parts.append(source[cursor:start_byte])
        parts.append(replacement)
        cursor = end_byte
    parts.append(source[cursor:])
    new_source = b"".join(parts)

    _verify_reparsed_source(
        new_source,
        plan,
        planned_entries,
        orig_inventory=orig_inventory,
        grammar_path=grammar_path,
    )
    return new_source


def _sanitize_sha256(digest: str | None) -> str | None:
    if digest is not None and SHA256_HEX_RE.fullmatch(digest):
        return digest
    return None


def _error_apply_report(
    flake_path: str,
    flake_sha256: str | None,
    entries: list[PlanEntry],
    errors: list[PlanError],
) -> PlanReport:
    sorted_errors = sort_errors(errors)
    summary = _summarize(entries, sorted_errors)
    report = PlanReport(
        mode=PlanMode.APPLY,
        flake_path=flake_path or "<unknown>",
        flake_sha256=_sanitize_sha256(flake_sha256),
        summary=summary,
        entries=entries,
        errors=sorted_errors,
    )
    validate_plan_wire_contract(report)
    return report


def _fsync_directory(dir_path: Path) -> None:
    dir_fd = os.open(dir_path, os.O_RDONLY)
    try:
        os.fsync(dir_fd)
    finally:
        os.close(dir_fd)


def _apply_plan_to_file(
    flake_path: str | Path,
    plan: PlanReport,
    *,
    inventory: InventoryReport | None = None,
    grammar_path: str | Path | None = None,
) -> PlanReport:
    """Internal transactional file applier used by ``apply_flake_updates``.

    Not intended for replaying stale serialized plans without fresh remote
    policy resolution.
    """
    path = Path(flake_path)

    try:
        _check_span_conflicts(plan)
    except EditConflictError as exc:
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            [],
            [
                PlanError(
                    code=ErrorCode.EDIT_CONFLICT,
                    message=str(exc),
                    input_name=exc.input_name,
                    line=exc.line,
                )
            ],
        )

    try:
        validate_plan_wire_contract(plan)
    except ContractViolationError as exc:
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            [],
            [PlanError(code=ErrorCode.SCHEMA_ERROR, message=str(exc))],
        )

    if plan.mode != PlanMode.PLAN or any(
        e.status == PlanStatus.UPDATED for e in plan.entries
    ):
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            [],
            [
                PlanError(
                    code=ErrorCode.SCHEMA_ERROR,
                    message="cannot apply a non-plan or already-applied report",
                )
            ],
        )

    if path.resolve(strict=False) != Path(plan.flake_path).resolve(strict=False):
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            [],
            [
                PlanError(
                    code=ErrorCode.EDIT_CONFLICT,
                    message=(
                        f"destination path {path} does not match planned flake_path "
                        f"{plan.flake_path}"
                    ),
                )
            ],
        )

    if plan.errors or any(e.status == PlanStatus.ERROR for e in plan.entries):
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            list(plan.entries),
            list(plan.errors),
        )

    # Always verify on-disk file existence, regular-file status, and digest even on no-op.
    try:
        source, st = read_regular_file(path)
    except OSError as exc:
        return _error_apply_report(
            str(path),
            plan.flake_sha256,
            list(plan.entries),
            [
                PlanError(
                    code=ErrorCode.IO_ERROR, message=f"failed to read {path}: {exc}"
                )
            ],
        )

    actual_sha = hashlib.sha256(source).hexdigest()
    if plan.flake_sha256 is None or actual_sha != plan.flake_sha256:
        return _error_apply_report(
            str(path),
            actual_sha,
            list(plan.entries),
            [
                PlanError(
                    code=ErrorCode.EDIT_CONFLICT,
                    message=(
                        f"source SHA-256 mismatch: expected {plan.flake_sha256}, "
                        f"found {actual_sha}"
                    ),
                )
            ],
        )

    planned_entries = [e for e in plan.entries if e.status == PlanStatus.UPDATE_PLANNED]
    if not planned_entries:
        return _error_apply_report(
            str(path),
            actual_sha,
            list(plan.entries),
            [],
        )

    try:
        new_source = apply_edits_in_memory(
            source,
            plan,
            expected_sha256=plan.flake_sha256,
            inventory=inventory,
            grammar_path=grammar_path,
        )
    except EditConflictError as exc:
        return _error_apply_report(
            str(path),
            actual_sha,
            list(plan.entries),
            [
                PlanError(
                    code=ErrorCode.EDIT_CONFLICT,
                    message=str(exc),
                    input_name=exc.input_name,
                    line=exc.line,
                )
            ],
        )

    orig_mode = stat.S_IMODE(st.st_mode)
    tmp_path: str | None = None
    replaced = False

    def _cleanup_tmp() -> str | None:
        nonlocal tmp_path
        if tmp_path is None:
            return None
        try:
            os.unlink(tmp_path)
            tmp_path = None
            return None
        except OSError as unlink_exc:
            return f"failed to clean up temp file {tmp_path}: {unlink_exc}"

    try:
        # Stage and fsync with restrictive mode first, then apply target mode via fchmod.
        with tempfile.NamedTemporaryFile(
            mode="wb",
            dir=path.parent,
            prefix=f".{path.name}.tmp.",
            delete=False,
        ) as tmp_file:
            tmp_path = tmp_file.name
            tmp_file.write(new_source)
            tmp_file.flush()
            os.fchmod(tmp_file.fileno(), orig_mode)
            os.fsync(tmp_file.fileno())

        # Recheck destination identity, mode, and digest immediately before atomic replace.
        disk_bytes, st2 = read_regular_file(path)
        disk_sha = hashlib.sha256(disk_bytes).hexdigest()
        if (
            disk_sha != plan.flake_sha256
            or st2.st_dev != st.st_dev
            or st2.st_ino != st.st_ino
            or stat.S_IMODE(st2.st_mode) != orig_mode
        ):
            cleanup_err = _cleanup_tmp()
            msg = (
                "concurrent modification detected immediately before replace "
                f"(expected digest {plan.flake_sha256}, found {disk_sha})"
            )
            if cleanup_err:
                msg = f"{msg}; {cleanup_err}"
            return _error_apply_report(
                str(path),
                disk_sha,
                list(plan.entries),
                [PlanError(code=ErrorCode.EDIT_CONFLICT, message=msg)],
            )

        os.replace(tmp_path, path)
        tmp_path = None
        replaced = True
        _fsync_directory(path.parent)
    except OSError as exc:
        cleanup_err = _cleanup_tmp()
        if replaced:
            msg = f"flake.nix was atomically replaced, but parent directory fsync failed: {exc}"
            result_sha = hashlib.sha256(new_source).hexdigest()
        else:
            msg = f"failed to replace {path}: {exc}"
            result_sha = actual_sha
        if cleanup_err:
            msg = f"{msg}; {cleanup_err}"
        return _error_apply_report(
            str(path),
            result_sha,
            list(plan.entries),
            [PlanError(code=ErrorCode.IO_ERROR, message=msg)],
        )
    except BaseException as exc:
        cleanup_err = _cleanup_tmp()
        if cleanup_err:
            exc.add_note(cleanup_err)
        raise

    new_sha256 = hashlib.sha256(new_source).hexdigest()
    applied_entries = [
        replace(entry, status=PlanStatus.UPDATED)
        if entry.status == PlanStatus.UPDATE_PLANNED
        else entry
        for entry in plan.entries
    ]
    report = PlanReport(
        mode=PlanMode.APPLY,
        flake_path=str(path),
        flake_sha256=new_sha256,
        summary=_summarize(applied_entries, []),
        entries=applied_entries,
        errors=[],
    )
    validate_plan_wire_contract(report)
    return report


def apply_flake_updates(
    flake_path: str | Path,
    *,
    resolver: GitHubReleaseResolver | None = None,
    lock_path: str | Path | None = None,
    grammar_path: str | Path | None = None,
) -> PlanReport:
    """Discover, resolve against fresh remote policy, and transactionally apply edits.

    This is the supported public apply entry point: it always re-validates
    source freshness and current remote policy before editing, and never
    modifies ``flake.lock``.
    """
    plan, inventory = plan_flake_updates(
        flake_path,
        resolver=resolver,
        lock_path=lock_path,
        grammar_path=grammar_path,
    )
    return _apply_plan_to_file(
        flake_path,
        plan,
        inventory=inventory,
        grammar_path=grammar_path,
    )
