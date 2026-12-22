"""Shared types for dispatch tracker adapters."""

from __future__ import annotations

import subprocess
from pathlib import Path
from typing import Any


class TrackerError(Exception):
    """A tracker operation failed; the message is safe to show the user."""


class Tracker:
    """Adapter interface. Subclasses override every method they support."""

    name = ""
    # CLI the adapter shells out to; used for clear "not installed" errors.
    cli: str | None = None
    hosts: tuple[str, ...] = ()

    def matches_url(self, host: str, path: str) -> bool:
        host = host.lower()
        return any(host == h or host.endswith("." + h) for h in self.hosts)

    def slug(self, ref: str) -> str:
        """Name used for the worktree, branch and session."""
        raise NotImplementedError

    def fetch(self, ref: str, cwd: Path, env: dict[str, str] | None) -> dict[str, str]:
        """Return title, body and url for the prompt."""
        raise NotImplementedError

    def claim(self, ref: str, cwd: Path, env: dict[str, str] | None) -> None:
        """Mark the ticket as being worked on; raise TrackerError on failure."""
        raise NotImplementedError

    def handoff(self, ref: str) -> str:
        """Closing line added to the agent prompt."""
        raise NotImplementedError


def run(
    argv: list[str], cwd: Path, env: dict[str, str] | None
) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            argv,
            cwd=str(cwd),
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
    except FileNotFoundError as exc:
        raise TrackerError(f"{argv[0]} CLI not found on PATH.") from exc
    except OSError as exc:
        raise TrackerError(f"Failed to execute {argv[0]}: {exc}") from exc


def run_checked(argv: list[str], cwd: Path, env: dict[str, str] | None) -> str:
    proc = run(argv, cwd, env)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise TrackerError(f"{' '.join(argv[:3])} failed: {detail}")
    return proc.stdout


def as_text(value: Any) -> str:
    return value if isinstance(value, str) else ""
