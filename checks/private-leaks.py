#!/usr/bin/env python3
"""Reject agent session IDs, private keys and home paths in this public repository."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

EVERYWHERE = (
    ("agent session ID", re.compile(rb"(?<![0-9A-Za-z])ses_[0-9A-Za-z]{10,}")),
    ("private key header", re.compile(rb"-----BEGIN [A-Z0-9 ]*PRIVATE KEY")),
)
# The lookbehind skips relative paths such as ../home/ or $PWD/home/, and the
# final character class skips placeholders such as /home/<user>.
HOME_PATH = ("absolute home path", re.compile(rb"(?<![\w.}>-])/(?:home|Users)/\w"))
PROSE_FILES = (Path("AGENTS.md"), Path("README.md"))
PROSE_DIRS = (Path("docs"), Path(".agents/skills"))


def is_prose(path: Path) -> bool:
    return path in PROSE_FILES or any(path.is_relative_to(d) for d in PROSE_DIRS)


def scan(root: Path, path: Path) -> list[str]:
    """Report findings without the matched text, which CI logs would republish."""
    rules = (*EVERYWHERE, HOME_PATH) if is_prose(path) else EVERYWHERE
    lines = (root / path).read_bytes().split(b"\n")
    return [
        f"{path}:{number}: {kind}"
        for number, line in enumerate(lines, 1)
        for kind, pattern in rules
        if pattern.search(line)
    ]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("files", nargs="*", type=Path, help="relative to --root")
    args = parser.parse_args(argv)
    findings = [f for path in args.files for f in scan(args.root, path)]
    for finding in findings:
        print(finding, file=sys.stderr)
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
