"""Compare the installed registry with Codex's model-visible legacy catalog."""

import json
import re
import sys
from pathlib import Path


def validate(prompt, root):
    expected = {p.name for p in root.iterdir() if not p.name.startswith(".")}
    if not expected:
        raise ValueError(f"empty skill root: {root}")
    blocks = [
        part["text"]
        for item in prompt
        for part in item.get("content", [])
        if part.get("text", "").startswith("<skills_instructions>\n")
    ]
    (catalog,) = blocks
    roots = dict(re.findall(r"^- `(r\d+)` = `([^`]+)`$", catalog, re.M))
    found = set()
    for name, description, alias, directory in re.findall(
        r"^- (\S+): (.*?)\(file: (r\d+)/([^/]+)/SKILL\.md\)$", catalog, re.M
    ):
        if name.split(":")[-1] != directory or not description.strip():
            continue
        actual = Path(roots[alias]) / directory / "SKILL.md"
        installed = root / directory / "SKILL.md"
        if installed.is_file() and actual.is_file() and actual.samefile(installed):
            found.add(directory)
    missing = sorted(expected - found)
    print(f"{len(found)}/{len(expected)} registry skills listed with descriptions")
    if missing:
        sys.exit("Missing or undescribed: " + ", ".join(missing))


if __name__ == "__main__":
    validate(json.load(sys.stdin), Path(sys.argv[1]))
