#!/usr/bin/env python3
"""Interactive Atuin picker backed by a dedicated AI prompt-history database.

Keeps AI prompts completely separate from shell command history (`history.db`).
Before launching `atuin search -i`, incrementally imports user prompts from
local agent history files (Pi, OpenCode, Claude Code, Codex, Antigravity CLI)
so prompts across all agents are immediately searchable in Atuin's UI.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import socket
import sqlite3
import subprocess
import sys
import time
from collections.abc import Iterator
from datetime import UTC, datetime
from pathlib import Path

ATUIN_BIN = os.environ.get("ATUIN_BIN", "@atuin@")
PROMPT_CONFIG_DIR = os.environ.get("ATUIN_PROMPT_CONFIG_DIR", "@promptConfigDir@")
DEFAULT_DB_PATH = Path.home() / ".local" / "share" / "atuin" / "agent-prompts.db"


def get_db_path() -> Path:
    override = os.environ.get("ATUIN_PROMPT_DB_PATH")
    if override:
        return Path(override)
    return DEFAULT_DB_PATH


def prompt_atuin_env(db_path: Path) -> dict[str, str]:
    env = os.environ.copy()
    env["ATUIN_CONFIG_DIR"] = PROMPT_CONFIG_DIR
    env["ATUIN_DATA_DIR"] = str(db_path.parent)
    env.setdefault("ATUIN_SESSION", "0123456789abcdef0123456789abcdef")
    return env


def ensure_db_initialized(db_path: Path, env: dict[str, str]) -> None:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    if db_path.exists() and db_path.stat().st_size > 0:
        return
    subprocess.run(
        [ATUIN_BIN, "history", "list"],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


def parse_iso_ns(value: object, fallback_ns: int) -> int:
    if isinstance(value, (int, float)):
        if value > 10**15:
            return int(value)
        if value > 10**12:
            return int(value * 1_000_000)
        return int(value * 1_000_000_000)
    if isinstance(value, str) and value:
        try:
            dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=UTC)
            return int(dt.timestamp() * 1_000_000_000)
        except ValueError:
            pass
    return fallback_ns


def extract_text(content: object) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts: list[str] = []
        for item in content:
            if isinstance(item, str):
                parts.append(item)
            elif isinstance(item, dict) and item.get("type") == "text":
                text = item.get("text")
                if isinstance(text, str):
                    parts.append(text)
        return "\n".join(parts)
    return ""


def iter_jsonl_prompts(
    path: Path,
    *,
    text_key: str,
    cwd_key: str | None,
    ts_key: str | None,
    author: str,
) -> Iterator[tuple[int, str, str, str]]:
    if not path.is_file():
        return
    fallback_ns = int(path.stat().st_mtime * 1_000_000_000)
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return
    for idx, line in enumerate(lines):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(obj, dict):
            continue
        text = obj.get(text_key)
        if not isinstance(text, str) or not text.strip():
            continue
        cwd = obj.get(cwd_key) if cwd_key else None
        if not isinstance(cwd, str) or not cwd:
            cwd = str(Path.home())
        ts_val = obj.get(ts_key) if ts_key else None
        ts_ns = parse_iso_ns(ts_val, fallback_ns + idx)
        yield (ts_ns, text, cwd, author)


def iter_pi_session_prompts(path: Path) -> Iterator[tuple[int, str, str, str]]:
    if not path.is_file():
        return
    fallback_ns = int(path.stat().st_mtime * 1_000_000_000)
    cwd = str(Path.home())
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return
    for idx, line in enumerate(lines):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(obj, dict):
            continue
        entry_type = obj.get("type")
        if entry_type == "session":
            session_cwd = obj.get("cwd")
            if isinstance(session_cwd, str) and session_cwd:
                cwd = session_cwd
            continue
        if entry_type != "message":
            continue
        msg = obj.get("message")
        if not isinstance(msg, dict) or msg.get("role") != "user":
            continue
        text = extract_text(msg.get("content"))
        if not text.strip():
            continue
        ts_ns = parse_iso_ns(
            msg.get("timestamp") or obj.get("timestamp"),
            fallback_ns + idx,
        )
        yield (ts_ns, text, cwd, "pi")


def collect_sources(home: Path) -> list[tuple[Path, str]]:
    sources: list[tuple[Path, str]] = []
    xdg_state = Path(os.environ.get("XDG_STATE_HOME", home / ".local" / "state"))

    candidates = [
        (home / ".claude" / "history.jsonl", "claude-code"),
        (home / ".codex" / "history.jsonl", "codex"),
        (home / ".gemini" / "antigravity-cli" / "history.jsonl", "antigravity"),
        (xdg_state / "opencode" / "prompt-history.jsonl", "opencode"),
    ]
    for path, kind in candidates:
        if path.is_file():
            sources.append((path, kind))

    pi_dir = Path(os.environ.get("PI_CODING_AGENT_DIR", home / ".pi" / "agent"))
    sessions_dir = pi_dir / "sessions"
    if sessions_dir.is_dir():
        for path in sessions_dir.rglob("*.jsonl"):
            if path.is_file():
                sources.append((path, "pi"))

    return sources


def iter_source_prompts(path: Path, kind: str) -> Iterator[tuple[int, str, str, str]]:
    if kind == "claude-code":
        yield from iter_jsonl_prompts(
            path,
            text_key="display",
            cwd_key="project",
            ts_key="timestamp",
            author="claude-code",
        )
    elif kind == "codex":
        yield from iter_jsonl_prompts(
            path,
            text_key="text",
            cwd_key=None,
            ts_key="ts",
            author="codex",
        )
    elif kind == "antigravity":
        yield from iter_jsonl_prompts(
            path,
            text_key="display",
            cwd_key="workspace",
            ts_key="timestamp",
            author="antigravity",
        )
    elif kind == "opencode":
        yield from iter_jsonl_prompts(
            path,
            text_key="text",
            cwd_key=None,
            ts_key="timestamp",
            author="opencode",
        )
    elif kind == "pi":
        yield from iter_pi_session_prompts(path)


def sync_prompts(db_path: Path) -> None:
    if not db_path.exists():
        return

    home = Path.home()
    state_path = db_path.with_suffix(".sync.json")
    prev_state: dict[str, list[int]] = {}
    if state_path.is_file():
        try:
            loaded = json.loads(state_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                prev_state = loaded
        except (OSError, json.JSONDecodeError):
            prev_state = {}

    sources = collect_sources(home)
    changed: list[tuple[Path, str, list[int]]] = []
    next_state: dict[str, list[int]] = {}

    for path, kind in sources:
        try:
            st = path.stat()
        except OSError:
            continue
        sig = [st.st_mtime_ns, st.st_size]
        key = str(path)
        next_state[key] = sig
        if prev_state.get(key) != sig:
            changed.append((path, kind, sig))

    if not changed:
        return

    user = os.environ.get("USER", "user")
    hostname = f"{socket.gethostname()}:{user}"
    rows: list[tuple[str, int, int, int, str, str, str, str, str, str]] = []

    for path, kind, _sig in changed:
        for ts_ns, text, cwd, agent in iter_source_prompts(path, kind):
            digest = hashlib.sha256(
                f"{agent}\0{ts_ns}\0{cwd}\0{text}".encode()
            ).hexdigest()[:32]
            rows.append(
                (
                    digest,
                    ts_ns,
                    0,
                    0,
                    text,
                    cwd,
                    f"prompt-{agent}",
                    hostname,
                    user,
                    agent,
                )
            )

    if rows:
        conn = sqlite3.connect(str(db_path), timeout=5.0)
        try:
            conn.executemany(
                """
                INSERT OR IGNORE INTO history
                    (id, timestamp, duration, exit, command, cwd, session, hostname, author, shell)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                rows,
            )
            conn.commit()
        finally:
            conn.close()

    try:
        tmp = state_path.with_suffix(".sync.json.tmp")
        tmp.write_text(json.dumps(next_state), encoding="utf-8")
        tmp.replace(state_path)
    except OSError:
        pass


def record_prompt(db_path: Path, agent: str, cwd: str, text: str) -> None:
    if not text.strip():
        return
    env = prompt_atuin_env(db_path)
    ensure_db_initialized(db_path, env)
    ts_ns = time.time_ns()
    user = os.environ.get("USER", "user")
    hostname = f"{socket.gethostname()}:{user}"
    digest = hashlib.sha256(f"{agent}\0{ts_ns}\0{cwd}\0{text}".encode()).hexdigest()[
        :32
    ]
    conn = sqlite3.connect(str(db_path), timeout=5.0)
    try:
        conn.execute(
            """
            INSERT OR IGNORE INTO history
                (id, timestamp, duration, exit, command, cwd, session, hostname, author, shell)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (digest, ts_ns, 0, 0, text, cwd, f"prompt-{agent}", hostname, user, agent),
        )
        conn.commit()
    finally:
        conn.close()


def cmd_pick(db_path: Path, sync_only: bool) -> int:
    env = prompt_atuin_env(db_path)
    ensure_db_initialized(db_path, env)
    sync_prompts(db_path)
    if sync_only:
        return 0
    os.execvpe(ATUIN_BIN, [ATUIN_BIN, "search", "-i"], env)
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Atuin AI prompt history picker")
    sub = parser.add_subparsers(dest="subcommand")

    pick_p = sub.add_parser("pick", help="Sync AI prompts and open interactive Atuin")
    pick_p.add_argument(
        "--sync-only",
        action="store_true",
        help="Sync prompt history without opening interactive UI",
    )

    rec_p = sub.add_parser("record", help="Record a submitted AI prompt")
    rec_p.add_argument("--agent", required=True, help="Agent name")
    rec_p.add_argument("--cwd", default=os.getcwd(), help="Working directory")

    args = parser.parse_args()
    db_path = get_db_path()

    if args.subcommand == "record":
        text = sys.stdin.read()
        record_prompt(db_path, args.agent, args.cwd, text)
        return 0

    sync_only = bool(getattr(args, "sync_only", False))
    return cmd_pick(db_path, sync_only=sync_only)


if __name__ == "__main__":
    raise SystemExit(main())
