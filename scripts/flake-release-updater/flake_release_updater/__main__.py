"""Module entry point for ``python3 -m flake_release_updater``."""

from __future__ import annotations

import sys


def _run() -> int:
    try:
        from .cli import main
    except ImportError as exc:
        sys.stderr.write(
            f"error: failed to import Python dependency ({exc}). "
            "Run inside 'nix develop' to use the pinned runtime environment.\n"
        )
        return 1
    return main()


if __name__ == "__main__":
    raise SystemExit(_run())
