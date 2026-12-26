"""Durable JSONL dispatch log helpers (stdlib-only)."""

from __future__ import annotations

import json
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

DEFAULT_LOG_SUBPATH = Path("dispatch") / "dispatches.jsonl"


def format_display_name(name: str, agent: str) -> str:
    """Format the multiplexer session/space display name with the agent suffix."""
    return f"{name} ({agent})"


def resolve_log_path(env: dict[str, str] | None = None) -> Path:
    """Resolve the dispatch JSONL log path from environment variables."""
    environ = os.environ if env is None else env
    override = environ.get("DISPATCH_LOG")
    if override:
        return Path(override)
    home = Path(environ.get("HOME") or str(Path.home()))
    state_home_raw = environ.get("XDG_STATE_HOME")
    state_home = Path(state_home_raw) if state_home_raw else home / ".local" / "state"
    return state_home / DEFAULT_LOG_SUBPATH


def _nonempty_str(value: Any) -> str | None:
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


def extract_launch_ids(
    multiplexer: str, launch_output: Any
) -> tuple[str | None, str | None]:
    """Extract (space_id, terminal_id) from multiplexer launch output."""
    if not isinstance(launch_output, dict):
        return None, None

    if multiplexer == "herdr-app":
        space_id = _nonempty_str(launch_output.get("space")) or _nonempty_str(
            launch_output.get("space_id")
        )
        terminal_id = _nonempty_str(launch_output.get("terminal")) or _nonempty_str(
            launch_output.get("terminal_id")
        )
        return space_id, terminal_id

    if multiplexer == "rex":
        space_id = _nonempty_str(launch_output.get("session_id")) or _nonempty_str(
            launch_output.get("window_id")
        )
        terminal_id = _nonempty_str(launch_output.get("block_id"))
        if terminal_id is None:
            windows = launch_output.get("initial_windows")
            if isinstance(windows, list) and windows:
                first = windows[0]
                if isinstance(first, dict):
                    if space_id is None:
                        space_id = _nonempty_str(first.get("window_id"))
                    block_ids = first.get("block_ids")
                    if isinstance(block_ids, list) and block_ids:
                        terminal_id = _nonempty_str(block_ids[0])
        return space_id, terminal_id

    return None, None


def build_record(
    *,
    repo_root: str,
    repo_name: str,
    name: str,
    branch: str,
    worktree_path: str,
    agent: str,
    agent_args: list[str],
    multiplexer: str,
    launch_output: Any,
    task: str | None,
    ref: str | None = None,
    now: datetime | None = None,
) -> dict[str, Any]:
    """Construct a single dispatch log record."""
    ts = (now or datetime.now(UTC)).astimezone(UTC).isoformat().replace("+00:00", "Z")
    space_id, terminal_id = extract_launch_ids(multiplexer, launch_output)
    return {
        "timestamp": ts,
        "repo_root": repo_root,
        "repo_name": repo_name,
        "name": name,
        "branch": branch,
        "ref": ref,
        "worktree_path": worktree_path,
        "agent": agent,
        "agent_args": list(agent_args),
        "multiplexer": multiplexer,
        "space_id": space_id,
        "terminal_id": terminal_id,
        "task": task,
    }


def append_record(record: dict[str, Any], log_path: Path) -> None:
    """Append one JSONL record to the dispatch log, creating parent dirs."""
    log_path.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(record, ensure_ascii=False) + "\n"
    with log_path.open("a", encoding="utf-8") as fh:
        fh.write(line)


def read_records(log_path: Path) -> tuple[list[dict[str, Any]], int]:
    """Read JSONL dispatch records, skipping corrupt lines without crashing.

    Returns (records, skipped_count).
    """
    if not log_path.exists():
        return [], 0

    records: list[dict[str, Any]] = []
    skipped = 0
    with log_path.open("r", encoding="utf-8", errors="replace") as fh:
        for raw_line in fh:
            line = raw_line.strip()
            if not line:
                continue
            try:
                parsed = json.loads(line)
            except json.JSONDecodeError:
                skipped += 1
                continue
            if not isinstance(parsed, dict):
                skipped += 1
                continue
            records.append(parsed)
    return records, skipped
