"""Compare the installed registry with Codex's model-visible legacy catalog."""

import json
import re
import subprocess
import sys
from pathlib import Path

import yaml


def selectable():
    with subprocess.Popen(
        ["codex", "app-server"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
    ) as server:

        def request(i, method, params):
            print(
                json.dumps(dict(id=i, method=method, params=params)),
                file=server.stdin,
                flush=True,
            )
            for line in server.stdout:
                response = json.loads(line)
                if response.get("id") == i:
                    return response["result"]
            raise RuntimeError(f"Codex exited during {method}")

        try:
            request(
                1,
                "initialize",
                {"clientInfo": {"name": "registry-check", "version": "1"}},
            )
            result = request(2, "skills/list", {"forceReload": True})
            (entry,) = result["data"]
            return {
                (s["name"].split(":")[-1], Path(s["path"]).resolve())
                for s in entry["skills"]
                if s["enabled"]
            }
        finally:
            server.terminate()


def implicit(directory):
    metadata = directory / "agents/openai.yaml"
    if not metadata.exists():
        return True
    return (
        yaml.safe_load(metadata.read_text())
        .get("policy", {})
        .get("allow_implicit_invocation", True)
    )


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
    automatic = {name for name in expected if implicit(root / name)}
    described = set()
    found = set()
    for name, description, alias, directory in re.findall(
        r"^- (\S+): (.*?)\(file: (r\d+)/([^/]+)/SKILL\.md\)$", catalog, re.M
    ):
        if name.split(":")[-1] != directory:
            continue
        actual = Path(roots[alias]) / directory / "SKILL.md"
        installed = root / directory / "SKILL.md"
        if installed.is_file() and actual.is_file() and actual.samefile(installed):
            found.add(directory)
            if description.strip():
                described.add(directory)
    inventory = selectable()
    unavailable = {
        n for n in expected if (n, (root / n / "SKILL.md").resolve()) not in inventory
    }
    errors = {
        "Missing or undescribed": automatic - described,
        "Explicit-only but listed": found - automatic,
        "Not selectable by name": unavailable,
    }
    if any(errors.values()):
        sys.exit(
            "\n".join(f"{k}: {', '.join(sorted(v))}" for k, v in errors.items() if v)
        )
    print(
        f"{len(expected)} selectable; {len(automatic)} automatic; {len(expected - automatic)} explicit-only"
    )


if __name__ == "__main__":
    validate(json.load(sys.stdin), Path(sys.argv[1]))
