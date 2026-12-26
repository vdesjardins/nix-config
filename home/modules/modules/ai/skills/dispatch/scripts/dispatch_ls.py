#!/usr/bin/env python3
"""List recorded agent dispatches from the durable JSONL dispatch log.

Stdlib-only CLI installed as `dispatch-ls`.
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from scripts.dispatch_log import read_records, resolve_log_path  # noqa: E402


def _parse_timestamp(value: Any) -> datetime:
    """Parse an ISO 8601 timestamp into an aware UTC datetime, or epoch min."""
    if not isinstance(value, str) or not value.strip():
        return datetime.min.replace(tzinfo=UTC)
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return datetime.min.replace(tzinfo=UTC)
    if dt.tzinfo is None:
        return dt.replace(tzinfo=UTC)
    return dt.astimezone(UTC)


def _format_timestamp(value: Any) -> str:
    """Render timestamp compactly in UTC for table output."""
    if not isinstance(value, str) or not value.strip():
        return "-"
    dt = _parse_timestamp(value)
    if dt == datetime.min.replace(tzinfo=UTC):
        return value.strip()
    return dt.strftime("%Y-%m-%d %H:%M:%SZ")


def _worktree_exists(record: dict[str, Any]) -> bool:
    wt = record.get("worktree_path")
    if not isinstance(wt, str) or not wt.strip():
        return False
    try:
        return Path(wt).exists()
    except OSError:
        return False


def _display_ref_or_name(record: dict[str, Any]) -> str:
    ref = record.get("ref")
    if isinstance(ref, str) and ref.strip():
        return ref.strip()
    name = record.get("name")
    if isinstance(name, str) and name.strip():
        return name.strip()
    branch = record.get("branch")
    if isinstance(branch, str) and branch.strip():
        return branch.strip()
    return "-"


def _matches_repo(record: dict[str, Any], repo_filter: str) -> bool:
    target = repo_filter.strip()
    repo_name = record.get("repo_name")
    if isinstance(repo_name, str) and repo_name.lower() == target.lower():
        return True
    repo_root = record.get("repo_root")
    if isinstance(repo_root, str) and (
        repo_root == target or Path(repo_root).name.lower() == target.lower()
    ):
        return True
    return False


def _matches_agent(record: dict[str, Any], agent_filter: str) -> bool:
    agent = record.get("agent")
    return isinstance(agent, str) and agent.lower() == agent_filter.strip().lower()


def _matches_name(record: dict[str, Any], name_filter: str) -> bool:
    target = name_filter.strip().lower()
    for field in ("name", "branch", "ref"):
        value = record.get(field)
        if isinstance(value, str) and value.strip().lower() == target:
            return True
    wt = record.get("worktree_path")
    if isinstance(wt, str) and wt.strip() and Path(wt).name.lower() == target:
        return True
    return False


def filter_and_sort(
    records: list[dict[str, Any]],
    *,
    repo: str | None = None,
    agent: str | None = None,
    name: str | None = None,
) -> list[dict[str, Any]]:
    """Filter records and sort newest-first (timestamp desc, then log order desc)."""
    indexed: list[tuple[int, dict[str, Any]]] = []
    for idx, rec in enumerate(records):
        if repo and not _matches_repo(rec, repo):
            continue
        if agent and not _matches_agent(rec, agent):
            continue
        if name and not _matches_name(rec, name):
            continue
        indexed.append((idx, rec))

    indexed.sort(
        key=lambda item: (_parse_timestamp(item[1].get("timestamp")), item[0]),
        reverse=True,
    )
    return [rec for _, rec in indexed]


def group_by_agent(sorted_records: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Group newest-first records by agent, returning the most recent per agent."""
    counts: dict[str, int] = {}
    latest: dict[str, dict[str, Any]] = {}
    order: list[str] = []

    for rec in sorted_records:
        raw_agent = rec.get("agent")
        agent_key = (
            raw_agent.strip()
            if isinstance(raw_agent, str) and raw_agent.strip()
            else "-"
        )
        counts[agent_key] = counts.get(agent_key, 0) + 1
        if agent_key not in latest:
            latest[agent_key] = rec
            order.append(agent_key)

    grouped: list[dict[str, Any]] = []
    for agent_key in order:
        entry = dict(latest[agent_key])
        entry["dispatch_count"] = counts[agent_key]
        grouped.append(entry)
    return grouped


def _render_table(headers: list[str], rows: list[list[str]]) -> str:
    widths = [len(h) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(cell))
    lines = [
        "  ".join(h.ljust(widths[i]) for i, h in enumerate(headers)).rstrip(),
    ]
    for row in rows:
        lines.append(
            "  ".join(cell.ljust(widths[i]) for i, cell in enumerate(row)).rstrip()
        )
    return "\n".join(lines)


def _format_entries(
    entries: list[dict[str, Any]],
    *,
    by_agent: bool,
    as_json: bool,
) -> str:
    enriched = [{**rec, "worktree_exists": _worktree_exists(rec)} for rec in entries]

    if as_json:
        return json.dumps(enriched, indent=2)

    if not enriched:
        return "No dispatches found."

    if by_agent:
        headers = [
            "AGENT",
            "COUNT",
            "LAST_USED",
            "NAME/REF",
            "REPO",
            "BRANCH",
            "WORKTREE",
        ]
        rows = [
            [
                str(rec.get("agent") or "-"),
                str(rec.get("dispatch_count", 1)),
                _format_timestamp(rec.get("timestamp")),
                _display_ref_or_name(rec),
                str(rec.get("repo_name") or "-"),
                str(rec.get("branch") or "-"),
                "exists" if rec["worktree_exists"] else "missing",
            ]
            for rec in enriched
        ]
        return _render_table(headers, rows)

    headers = ["TIMESTAMP", "AGENT", "NAME/REF", "REPO", "BRANCH", "WORKTREE"]
    rows = [
        [
            _format_timestamp(rec.get("timestamp")),
            str(rec.get("agent") or "-"),
            _display_ref_or_name(rec),
            str(rec.get("repo_name") or "-"),
            str(rec.get("branch") or "-"),
            "exists" if rec["worktree_exists"] else "missing",
        ]
        for rec in enriched
    ]
    return _render_table(headers, rows)


def _non_negative_int(value: str) -> int:
    try:
        parsed = int(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid integer value: {value!r}") from exc
    if parsed < 0:
        raise argparse.ArgumentTypeError("--limit must be >= 0")
    return parsed


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="dispatch-ls",
        description="List agent dispatches from the local dispatch log.",
    )
    parser.add_argument(
        "--repo",
        help="Filter by repository name or root path.",
    )
    parser.add_argument(
        "--agent",
        help="Filter by agent name (e.g., pi, claude, codex, agy).",
    )
    parser.add_argument(
        "--name",
        help="Show the full dispatch history for one worktree/branch/ticket ref.",
    )
    parser.add_argument(
        "--limit",
        type=_non_negative_int,
        default=None,
        help="Maximum number of entries to show.",
    )
    parser.add_argument(
        "--by-agent",
        action="store_true",
        help="Group by agent and show the most recent dispatch for each agent.",
    )
    parser.add_argument(
        "--json",
        dest="as_json",
        action="store_true",
        help="Emit JSON output for scripting.",
    )
    parser.add_argument(
        "--log",
        type=Path,
        default=None,
        help="Path to the dispatch JSONL log (default: $XDG_STATE_HOME/dispatch/dispatches.jsonl).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    log_path = args.log if args.log is not None else resolve_log_path()

    try:
        records, skipped = read_records(log_path)
    except OSError as exc:
        print(
            f"Warning: could not read dispatch log {log_path}: {exc}", file=sys.stderr
        )
        records, skipped = [], 0

    if skipped:
        print(
            f"Warning: skipped {skipped} corrupt line(s) in {log_path}",
            file=sys.stderr,
        )

    entries = filter_and_sort(
        records,
        repo=args.repo,
        agent=args.agent,
        name=args.name,
    )
    if args.by_agent:
        entries = group_by_agent(entries)
    if args.limit is not None:
        entries = entries[: args.limit]

    print(_format_entries(entries, by_agent=args.by_agent, as_json=args.as_json))
    return 0


if __name__ == "__main__":
    sys.exit(main())
