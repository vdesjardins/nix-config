"""Report validation and rendering helpers for the Dagu nix-update workflow (nix-dsm.7).

Validates ``flake-release-update apply`` JSON reports, produces allowlisted
agent-facing summaries, emits partial-update lock-failure diagnostics, and
renders bounded, Markdown-safe PR bodies and ``last-update-result.json``
payloads separating release-input ref advancements from lock/package changes.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Any

from .models import SCHEMA_VERSION, PlanStatus

MAX_LIST_ITEMS = 50
MAX_PR_BODY_CHARS = 60_000
MAX_COMMIT_MSG_CHARS = 8_000
MAX_FIX_NOTES_CHARS = 12_000

_REQUIRED_SUMMARY_KEYS = ("total", "updates", "up_to_date", "skipped", "errors")
_ALLOWED_APPLY_STATUSES = {
    s.value for s in PlanStatus if s != PlanStatus.UPDATE_PLANNED
}


def _safe_inline_code(text: str) -> str:
    """Wrap text in a Markdown inline code span safe against backticks and newlines."""
    clean = " ".join(str(text).splitlines()).strip()
    runs = re.findall(r"`+", clean)
    fence = "`" * (max((len(r) for r in runs), default=0) + 1)
    if clean.startswith("`") or clean.endswith("`"):
        return f"{fence} {clean} {fence}"
    return f"{fence}{clean}{fence}"


def _safe_text(text: str, *, max_len: int = 200) -> str:
    """Sanitize single-line descriptive text for Markdown list items."""
    clean = " ".join(str(text).splitlines()).strip()
    if len(clean) > max_len:
        clean = clean[: max_len - 3] + "..."
    return clean


def _safe_code_fence(text: str) -> str:
    """Return a backtick fence longer than any backtick run in text."""
    runs = re.findall(r"`+", text)
    return "`" * max(3, max((len(r) for r in runs), default=0) + 1)


def load_and_validate_apply_report(
    path: Path,
    *,
    allow_errors: bool = False,
) -> dict[str, Any]:
    """Load and strictly validate a flake-release-update apply JSON report."""
    if not path.is_file():
        raise ValueError(f"release report file not found: {path}")
    raw = path.read_text(encoding="utf-8").strip()
    if not raw:
        raise ValueError(f"release report file is empty: {path}")
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ValueError(f"release report is not valid JSON: {exc}") from None

    if not isinstance(data, dict):
        raise ValueError("release report JSON must be an object")

    if data.get("schema_version") != SCHEMA_VERSION:
        raise ValueError(
            f"unsupported release report schema_version: {data.get('schema_version')!r}"
        )

    if data.get("mode") != "apply":
        raise ValueError(
            f"release report mode must be 'apply', got {data.get('mode')!r}"
        )

    summary = data.get("summary")
    if not isinstance(summary, dict):
        raise ValueError("release report missing 'summary' object")
    for key in _REQUIRED_SUMMARY_KEYS:
        val = summary.get(key)
        if not isinstance(val, int) or isinstance(val, bool) or val < 0:
            raise ValueError(f"release report summary.{key} must be a non-negative int")

    entries = data.get("entries")
    if not isinstance(entries, list):
        raise ValueError("release report missing 'entries' list")
    for idx, entry in enumerate(entries):
        if not isinstance(entry, dict):
            raise ValueError(f"release report entries[{idx}] must be an object")
        status = entry.get("status")
        if status not in _ALLOWED_APPLY_STATUSES:
            raise ValueError(
                f"release report entries[{idx}] has invalid apply status: {status!r}"
            )
        if not isinstance(entry.get("input_name"), str) or not entry["input_name"]:
            raise ValueError(f"release report entries[{idx}] missing input_name")

    errors = data.get("errors")
    if not isinstance(errors, list):
        raise ValueError("release report missing 'errors' list")

    if not allow_errors and (summary["errors"] > 0 or len(errors) > 0):
        raise ValueError(
            f"release report contains {max(summary['errors'], len(errors))} error(s)"
        )

    return data


def summarize_release_updates(
    report: dict[str, Any] | None,
    *,
    final_flake_text: str | None = None,
) -> dict[str, Any]:
    """Extract normalized release-update summary data for JSON and PR rendering."""
    if report is None:
        return {
            "ran": False,
            "summary": None,
            "updated": [],
            "reverted_or_modified": [],
            "skipped": [],
            "errors": [],
        }

    summary = report["summary"]
    entries = report["entries"]
    errors = report["errors"]

    updated: list[dict[str, Any]] = []
    reverted_or_modified: list[dict[str, Any]] = []
    skipped: list[dict[str, Any]] = []

    for entry in entries:
        status = entry["status"]
        if status == PlanStatus.UPDATED.value:
            item = {
                "input_name": entry["input_name"],
                "current_ref": entry.get("current_ref"),
                "target_ref": entry.get("target_ref"),
            }
            if (
                final_flake_text is not None
                and item["target_ref"]
                and item["target_ref"] not in final_flake_text
            ):
                reverted_or_modified.append(item)
            else:
                updated.append(item)
        elif status not in (PlanStatus.UP_TO_DATE.value, PlanStatus.ERROR.value):
            skipped.append(
                {
                    "input_name": entry["input_name"],
                    "status": status,
                    "reason": entry.get("reason", ""),
                }
            )

    normalized_errors: list[dict[str, Any]] = [
        {
            "code": err.get("code"),
            "input_name": err.get("input_name"),
            "line": err.get("line"),
            "message": err.get("message", ""),
        }
        for err in errors
    ]

    return {
        "ran": True,
        "summary": {
            "total": int(summary["total"]),
            "updates": int(summary["updates"]),
            "up_to_date": int(summary["up_to_date"]),
            "skipped": int(summary["skipped"]),
            "errors": int(summary["errors"]),
        },
        "updated": updated,
        "reverted_or_modified": reverted_or_modified,
        "skipped": skipped,
        "errors": normalized_errors,
    }


def render_agent_summary(release_updates: dict[str, Any]) -> str:
    """Render an allowlisted, secret-free summary for the commit-message agent."""
    if not release_updates.get("ran"):
        return "Flake release advancement was skipped (UPDATE_FLAKE=false).\n"

    counts = release_updates["summary"]
    lines = [
        "Flake Release Update Summary (validated apply report):",
        f"- Counts: {counts['updates']} updated, {counts['up_to_date']} up-to-date, "
        f"{counts['skipped']} skipped, {counts['errors']} errors",
    ]
    if release_updates["updated"]:
        lines.append("- Updated inputs:")
        for item in release_updates["updated"][:MAX_LIST_ITEMS]:
            lines.append(
                f"  - {item['input_name']}: {item['current_ref']} -> {item['target_ref']}"
            )
    else:
        lines.append("- Updated inputs: none")
    return "\n".join(lines) + "\n"


def render_lock_failure_diagnostic(report: dict[str, Any]) -> str:
    """Render an explicit partial-update diagnostic when nix flake update fails."""
    release_updates = summarize_release_updates(report)
    updated = release_updates["updated"]
    if updated:
        refs = ", ".join(
            f"{item['input_name']} ({item['current_ref']} -> {item['target_ref']})"
            for item in updated[:MAX_LIST_ITEMS]
        )
        return (
            "PARTIAL UPDATE FAILURE: flake.nix release refs were advanced "
            f"({refs}), but downstream 'nix flake update' lock refresh failed.\n"
        )
    return (
        "LOCK REFRESH FAILURE: 'nix flake update' failed "
        "(no flake.nix release refs were advanced in this run).\n"
    )


def split_lock_and_package_files(
    changed_files: Sequence[str],
    *,
    include_flake_nix: bool = False,
) -> list[str]:
    """Return sorted deduplicated changed files; exclude flake.nix only when attributed."""
    result = {f.strip() for f in changed_files if f.strip()}
    if not include_flake_nix:
        result.discard("flake.nix")
    return sorted(result)


def _append_bounded(
    lines: list[str],
    items: Sequence[str],
    *,
    limit: int = MAX_LIST_ITEMS,
) -> None:
    for item in items[:limit]:
        lines.append(item)
    if len(items) > limit:
        lines.append(f"  - ... and {len(items) - limit} more omitted")


def _read_fix_notes(path: Path | None) -> str:
    if path is not None and path.is_file() and not path.is_symlink():
        with path.open(encoding="utf-8", errors="replace") as stream:
            raw = stream.read(MAX_FIX_NOTES_CHARS + 1)
        notes = "".join(
            c for c in raw[:MAX_FIX_NOTES_CHARS] if c.isprintable() or c in "\n\t"
        ).strip()
        if notes:
            # Keep Markdown lists and emphasis but do not embed raw HTML.
            notes = notes.replace("<", "&lt;")
            return notes + (
                "\n\n... (notes truncated)" if len(raw) > MAX_FIX_NOTES_CHARS else ""
            )
    return "AI-assisted fixes were applied, but no structured fix notes were recorded."


def render_pr_body(
    *,
    summary: str,
    commit_msg: str,
    release_updates: dict[str, Any],
    lock_and_package_files: Sequence[str],
    ai_fix_summary: str | None = None,
    formatter_notes: Sequence[str] = (),
) -> str:
    """Render a bounded, Markdown-safe unified PR body."""
    lines: list[str] = [
        "Automated Nix flake & package update from `falcon`.",
        "",
        f"- **Status**: {_safe_text(summary)}",
        "- **Cache**: Built closures pinned on Harmonia (`https://cache.kube-stack.org`)",
        "",
    ]
    if formatter_notes:
        lines.append("### Automatic formatting")
        _append_bounded(
            lines, [f"- {_safe_inline_code(note)}" for note in formatter_notes]
        )
        lines.append("")
    lines.append("### Release Input Changes")

    if not release_updates.get("ran"):
        lines.append("- Skipped (`UPDATE_FLAKE=false`).")
    else:
        counts = release_updates["summary"]
        lines.append(
            f"- **Summary**: {counts['updates']} updated, {counts['up_to_date']} up-to-date, "
            f"{counts['skipped']} skipped, {counts['errors']} errors"
        )
        updated = release_updates["updated"]
        if updated:
            lines.append("- **Updated inputs**:")
            _append_bounded(
                lines,
                [
                    f"  - {_safe_inline_code(item['input_name'])}: "
                    f"{_safe_inline_code(item['current_ref'])} -> "
                    f"{_safe_inline_code(item['target_ref'])}"
                    for item in updated
                ],
            )
        else:
            lines.append("- **Updated inputs**: none")

        reverted = release_updates.get("reverted_or_modified") or []
        if reverted:
            lines.append("- **Reverted / modified after repair**:")
            _append_bounded(
                lines,
                [
                    f"  - {_safe_inline_code(item['input_name'])}: planned "
                    f"{_safe_inline_code(item['current_ref'])} -> "
                    f"{_safe_inline_code(item['target_ref'])} (not present in final `flake.nix`)"
                    for item in reverted
                ],
            )

        skipped = release_updates["skipped"]
        if skipped:
            lines.append("- **Skipped / unchanged refs**:")
            _append_bounded(
                lines,
                [
                    f"  - {_safe_inline_code(item['input_name'])} "
                    f"({_safe_inline_code(item['status'])}): {_safe_text(item['reason'])}"
                    for item in skipped
                ],
            )

        errors = release_updates["errors"]
        if errors:
            lines.append("- **Errors**:")
            _append_bounded(
                lines,
                [
                    f"  - {_safe_inline_code('[' + str(err['code']) + ']')}"
                    + (
                        f" ({_safe_inline_code(err['input_name'])})"
                        if err.get("input_name")
                        else ""
                    )
                    + f": {_safe_text(err['message'])}"
                    for err in errors
                ],
            )

    if ai_fix_summary is not None:
        lines.extend(["", "### AI Fix Summary", "", ai_fix_summary])

    packages = []
    other = []
    for path in lock_and_package_files:
        (
            packages if path == "flake.lock" or path.startswith("packages/") else other
        ).append(path)
    lines.extend(["", "### Lock & Package Changes"])
    if packages:
        _append_bounded(
            lines,
            [f"- {_safe_inline_code(path)}" for path in packages],
        )
    else:
        lines.append("- None")

    if other:
        lines.extend(["", "### Other Modified Files"])
        _append_bounded(lines, [f"- {_safe_inline_code(path)}" for path in other])

    bounded_msg = commit_msg.rstrip("\n")
    if len(bounded_msg) > MAX_COMMIT_MSG_CHARS:
        bounded_msg = bounded_msg[:MAX_COMMIT_MSG_CHARS] + "\n... (truncated)"
    fence = _safe_code_fence(bounded_msg)
    lines.extend(["", fence, bounded_msg, fence])

    body = "\n".join(lines) + "\n"
    if len(body) > MAX_PR_BODY_CHARS:
        notice = "\n\n...(PR body truncated to stay within GitHub size limits)\n"
        body = body[: MAX_PR_BODY_CHARS - len(notice)] + notice
    return body


def build_result_payload(
    *,
    status: str,
    pr_url: str,
    summary: str,
    ai_assisted: bool,
    release_updates: dict[str, Any],
    lock_and_package_files: Sequence[str],
    commit_sha: str | None = None,
) -> dict[str, Any]:
    """Build the unified last-update-result.json payload."""
    payload: dict[str, Any] = {
        "status": status,
        "pr_url": pr_url,
        "summary": summary,
        "ai_assisted": ai_assisted,
        "release_updates": release_updates,
        "lock_and_package_files": list(lock_and_package_files),
    }
    if commit_sha:
        payload["commit_sha"] = commit_sha
    return payload


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="workflow_report",
        description="Validate apply reports and render PR/result payloads for Dagu nix-update.",
        allow_abbrev=False,
    )
    parser.add_argument("--release-report", type=Path, default=None)
    parser.add_argument(
        "--update-flake-enabled",
        choices=("true", "false"),
        default="true",
    )
    parser.add_argument("--validate-only", action="store_true")
    parser.add_argument("--lock-failure-diagnostic", action="store_true")
    parser.add_argument("--agent-summary-out", type=Path, default=None)
    parser.add_argument("--status", default="pr_ready")
    parser.add_argument("--pr-url", default="")
    parser.add_argument("--commit-sha", default="")
    parser.add_argument("--summary", default="")
    parser.add_argument("--ai-assisted", choices=("true", "false"), default="false")
    parser.add_argument("--ai-fix-notes-file", type=Path, default=None)
    parser.add_argument("--commit-msg-file", type=Path, default=None)
    parser.add_argument("--formatter-notes", type=Path)
    parser.add_argument("--changed-files-file", type=Path, default=None)
    parser.add_argument("--flake-path", type=Path, default=None)
    parser.add_argument("--pr-body-out", type=Path, default=None)
    parser.add_argument("--result-json-out", type=Path, default=None)
    args = parser.parse_args(argv)

    update_flake_enabled = args.update_flake_enabled == "true"

    if args.lock_failure_diagnostic:
        if args.release_report is None:
            print(
                "ERROR: --release-report is required for --lock-failure-diagnostic",
                file=sys.stderr,
            )
            return 2
        try:
            report = load_and_validate_apply_report(args.release_report)
        except ValueError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1
        sys.stdout.write(render_lock_failure_diagnostic(report))
        return 0

    report: dict[str, Any] | None = None
    if update_flake_enabled:
        if args.release_report is None:
            print(
                "ERROR: --release-report is required when UPDATE_FLAKE=true",
                file=sys.stderr,
            )
            return 2
        try:
            report = load_and_validate_apply_report(args.release_report)
        except ValueError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1

    final_flake_text: str | None = None
    if args.flake_path is not None and args.flake_path.is_file():
        final_flake_text = args.flake_path.read_text(encoding="utf-8")

    release_updates = summarize_release_updates(
        report, final_flake_text=final_flake_text
    )

    if args.agent_summary_out is not None:
        args.agent_summary_out.write_text(
            render_agent_summary(release_updates),
            encoding="utf-8",
        )

    if args.validate_only:
        return 0

    if not args.summary:
        print(
            "ERROR: --summary is required when rendering PR/result outputs",
            file=sys.stderr,
        )
        return 2

    changed_files: list[str] = []
    if args.changed_files_file is not None and args.changed_files_file.is_file():
        changed_files = args.changed_files_file.read_text(encoding="utf-8").splitlines()

    # Include flake.nix in Lock & Package Changes if it was edited without an attributed release update
    include_flake_nix = (
        not update_flake_enabled
        or len(release_updates["updated"]) == 0
        or len(release_updates["reverted_or_modified"]) > 0
    )
    lock_and_package_files = split_lock_and_package_files(
        changed_files,
        include_flake_nix=include_flake_nix,
    )

    commit_msg = ""
    if args.commit_msg_file is not None and args.commit_msg_file.is_file():
        commit_msg = args.commit_msg_file.read_text(encoding="utf-8").strip()

    if args.pr_body_out is not None:
        pr_body = render_pr_body(
            ai_fix_summary=_read_fix_notes(args.ai_fix_notes_file)
            if args.ai_assisted == "true"
            else None,
            summary=args.summary,
            commit_msg=commit_msg,
            release_updates=release_updates,
            lock_and_package_files=lock_and_package_files,
            formatter_notes=(
                args.formatter_notes.read_text(encoding="utf-8").splitlines()
                if args.formatter_notes and args.formatter_notes.is_file()
                else ()
            ),
        )
        args.pr_body_out.write_text(pr_body, encoding="utf-8")

    if args.result_json_out is not None:
        payload = build_result_payload(
            status=args.status,
            pr_url=args.pr_url,
            summary=args.summary,
            ai_assisted=(args.ai_assisted == "true"),
            release_updates=release_updates,
            lock_and_package_files=lock_and_package_files,
            commit_sha=args.commit_sha or None,
        )
        tmp_out = args.result_json_out.with_suffix(".json.tmp")
        tmp_out.write_text(
            json.dumps(payload, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
        tmp_out.replace(args.result_json_out)

    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
