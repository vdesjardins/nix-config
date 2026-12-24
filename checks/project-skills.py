#!/usr/bin/env python3
"""Check that the project skills in .agents/skills still match the repository."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

SKILLS = Path(".agents/skills")
# Fixed, so that removing or renaming one of these still reports stale mentions.
PATH_ROOTS = (
    ".agents",
    ".claude",
    ".github",
    "checks",
    "docs",
    "home",
    "hosts",
    "lib",
    "misc",
    "overlays",
    "packages",
    "scripts",
    "systems",
)
README_ROOTS = ("home/modules", "hosts/modules", "packages")

FENCE = re.compile(r"^```.*?^```", re.MULTILINE | re.DOTALL)
SPAN = re.compile(r"`([^`]+)`")
LINK = re.compile(r"\[[^\]]*\]\(\s*<?([^)\s>]+)>?[^)]*\)")
PLACEHOLDER = re.compile(r"<[^<>/]*>")


def split_code(text: str) -> tuple[str, list[str]]:
    """Return the prose without code, and the contents of all code."""
    code = FENCE.findall(text)
    prose = FENCE.sub("", text)
    code += SPAN.findall(prose)
    return SPAN.sub("", prose), code


def link_errors(root: Path, doc: Path, prose: str) -> tuple[list[str], set[Path]]:
    errors: list[str] = []
    targets: set[Path] = set()
    for link in LINK.findall(prose):
        if "://" in link or link.startswith(("#", "mailto:")):
            continue
        target = (doc.parent / link.split("#")[0]).resolve()
        if target.exists() and target.is_relative_to(root):
            targets.add(target)
        else:
            errors.append(f"{doc.relative_to(root)}: broken link {link}")
    return errors, targets


def code_errors(root: Path, doc: Path, code: list[str]) -> list[str]:
    errors: list[str] = []
    name = doc.relative_to(root)
    makefile = root / "Makefile"
    make_text = makefile.read_text() if makefile.is_file() else ""
    for chunk in code:
        for target in re.findall(r"\bmake +([\w-]+(?:/[\w-]+)*)", chunk):
            if not re.search(rf"^{re.escape(target)}:", make_text, re.MULTILINE):
                errors.append(f"{name}: unknown make target {target}")
        for word in re.split(r"[\s=\"';()]+", chunk):
            path = word.removeprefix("./").rstrip(".,:")
            if "/" not in path or path.split("/")[0] not in PATH_ROOTS:
                continue
            pattern = PLACEHOLDER.sub("*", path).rstrip("/")
            if not any(root.glob(pattern)):
                errors.append(f"{name}: missing path {path}")
    return errors


def frontmatter_errors(doc: Path, text: str, skill: str) -> list[str]:
    match = re.match(r"---\n(.*?)\n---\n", text, re.DOTALL)
    fields = dict(
        re.findall(r"^(\w+):[ \t]*(.*)$", match.group(1) if match else "", re.M)
    )
    errors = []
    if fields.get("name") != skill:
        errors.append(f"{SKILLS / skill}: frontmatter name must be {skill}")
    if not fields.get("description", "").strip():
        errors.append(f"{SKILLS / skill}: frontmatter needs a description")
    return errors


def check(root: Path) -> list[str]:
    root = root.resolve()
    errors: list[str] = []
    linked_by: dict[str, set[Path]] = {}
    skills = sorted(p.name for p in (root / SKILLS).glob("*") if p.is_dir())
    if not skills:
        return [f"{SKILLS}: no skills found"]

    agents = root / "AGENTS.md"
    agents_text = agents.read_text() if agents.is_file() else ""
    errors += link_errors(root, agents, split_code(agents_text)[0])[0]

    for skill in skills:
        doc = root / SKILLS / skill / "SKILL.md"
        if not doc.is_file():
            errors.append(f"{SKILLS / skill}: missing SKILL.md")
            continue
        text = doc.read_text()
        prose, code = split_code(text)
        found, targets = link_errors(root, doc, prose)
        errors += found + code_errors(root, doc, code)
        errors += frontmatter_errors(doc, text, skill)
        linked_by[skill] = targets

        if str(SKILLS / skill / "SKILL.md") not in agents_text:
            errors.append(f"AGENTS.md: does not list {SKILLS / skill}/SKILL.md")
        # Claude Code discovers project skills only under .claude/skills.
        alias = root / ".claude/skills" / skill
        if not (alias.is_symlink() and alias.resolve() == doc.parent):
            errors.append(f".claude/skills/{skill}: must link to {SKILLS / skill}")

    for alias in sorted((root / ".claude/skills").glob("*")):
        if alias.is_symlink() and not alias.exists():
            errors.append(f".claude/skills/{alias.name}: dangling link")

    for adr in sorted((root / "docs/adr").glob("[0-9]*.md")):
        match = re.search(r"^area:[ \t]*(\S+)", adr.read_text(), re.MULTILINE)
        area = match.group(1) if match else None
        if area not in skills:
            errors.append(f"{adr.relative_to(root)}: no skill for area {area}")
        elif adr not in linked_by.get(area, set()):
            errors.append(f"{adr.relative_to(root)}: not linked from skill {area}")

    linked = set().union(*linked_by.values())
    for base in README_ROOTS:
        for readme in sorted((root / base).rglob("README.md")):
            parts = readme.relative_to(root).parts
            if {"tests", "node_modules"} & set(parts):
                continue
            if readme.resolve() not in linked:
                errors.append(
                    f"{readme.relative_to(root)}: not linked from any skill in {SKILLS}"
                )
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd())
    errors = check(parser.parse_args().root)
    for error in errors:
        print(error, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
