"""Validate selected discovery entries and their bundled local Markdown links."""

import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

bundle = Path(sys.argv[1])
manifest = json.loads((bundle / "manifest.json").read_text())
expected = {entry["name"] for entry in manifest}
actual = {path.parent.name for path in (bundle / "skills").glob("*/SKILL.md")}
assert actual == expected, (actual, expected)

entries = {entry["name"]: entry for entry in manifest}
checked = 0
for name in sorted(expected):
    root = bundle / "skills" / name
    entry = entries[name]
    allowed = [root] + [
        bundle / "skills" / dep
        for dep in entry["requires"]
        if dep in entries and entries[dep]["collection"] == entry["collection"]
    ]
    skill = (root / "SKILL.md").read_text()
    assert re.search(rf"^name: {re.escape(name)}$", skill, re.MULTILINE), name
    assert re.search(r"^description: .+", skill, re.MULTILINE), name
    for document in root.rglob("*.md"):
        prose = re.sub(r"```[^\n]*\n.*?```", "", document.read_text(), flags=re.DOTALL)
        for link in re.findall(r"\]\(([^)\s]+)(?:\s+[^)]*)?\)", prose):
            parts = urlsplit(link)
            if parts.scheme or parts.netloc or not parts.path:
                continue
            relative = Path(unquote(parts.path))
            assert not relative.is_absolute(), f"{document}: absolute link {link}"
            target = (document.parent / relative).resolve()
            assert any(target.is_relative_to(base.absolute()) for base in allowed), (
                f"{document}: disallowed {link}"
            )
            assert target.exists(), f"{document}: missing {link}"
            checked += 1

# Exercise resources referred to in prose rather than Markdown links.
if "diagnosing-bugs" in expected:
    assert (bundle / "skills/diagnosing-bugs/scripts/hitl-loop.template.sh").is_file()
if "security-and-hardening" in expected:
    assert (
        bundle / "skills/security-and-hardening/references/shared/security-checklist.md"
    ).is_file()

print(f"Validated {len(expected)} skills and {checked} local Markdown links")
