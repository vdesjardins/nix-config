"""Fail loudly, after retries, when the Beads tracker cannot be queried."""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import time
from pathlib import Path

FAILURE_FILE = "beads-failure.txt"
# Rides out a Dolt server restart or a tailnet that is still coming up.
DELAYS = (5, 15, 30, 60)


def _probe(repo: Path) -> str | None:
    """Return None when bd can read the tracker, else a one-line reason."""
    try:
        proc = subprocess.run(
            ["bd", "--readonly", "list", "--limit", "1", "--json"],
            cwd=repo,
            capture_output=True,
            text=True,
            check=False,
            timeout=60,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        return type(error).__name__
    if proc.returncode == 0:
        return None
    lines = (proc.stderr or proc.stdout).strip().splitlines()
    errors = [line for line in lines if line.startswith("Error")]
    return (errors or lines or [f"bd exited {proc.returncode}"])[0][:300]


def check(repo: Path, state_dir: Path, delays: tuple[int, ...] = DELAYS) -> bool:
    attempts = len(delays) + 1
    for attempt in range(1, attempts + 1):
        reason = _probe(repo)
        if reason is None:
            return True
        print(f"bd attempt {attempt}/{attempts} failed: {reason}", file=sys.stderr)
        if attempt < attempts:
            time.sleep(delays[attempt - 1])
    port = os.environ.get("BEADS_DOLT_SERVER_PORT", "unset")
    message = (
        f"Beads is unreachable after {attempts} attempts "
        f"(BEADS_DOLT_SERVER_PORT={port}): {reason}"
    )
    print(message, file=sys.stderr)
    (state_dir / FAILURE_FILE).write_text(message + "\n", encoding="utf-8")
    return False


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--state-dir", type=Path, default=Path("/var/lib/dagu"))
    args = parser.parse_args(argv)
    return 0 if check(args.repo, args.state_dir) else 1


if __name__ == "__main__":
    sys.exit(main())
