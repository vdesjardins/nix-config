#!/usr/bin/env python3
"""Require Home Manager module test suites to use the independence harness."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

MODULES = Path("home/modules/modules")
EXCEPTIONS = Path("checks/module-test-harness-exceptions.txt")
HARNESS = ("module-independence-eval.nix", "checkModule")


def uses_harness(suite: Path) -> bool:
    code = "\n".join(
        line
        for line in suite.read_text().splitlines()
        if not line.lstrip().startswith("#")
    )
    return all(marker in code for marker in HARNESS)


def errors(root: Path) -> list[str]:
    listed = root / EXCEPTIONS
    exceptions = {
        line.strip()
        for line in (listed.read_text().splitlines() if listed.is_file() else [])
        if line.strip() and not line.startswith("#")
    }
    suites = {
        path.relative_to(root).as_posix(): uses_harness(path)
        for path in (root / MODULES).glob("**/tests/default.nix")
    }
    found = [
        f"{suite}: use checks/module-independence-eval.nix (see checks/README.md)"
        for suite, uses in suites.items()
        if not uses and suite not in exceptions
    ]
    found += [
        f"{EXCEPTIONS}: remove {suite}, which no longer needs an exception"
        for suite in exceptions
        if suites.get(suite, True)
    ]
    return sorted(found)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd())
    found = errors(parser.parse_args().root.resolve())
    for error in found:
        print(error, file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
