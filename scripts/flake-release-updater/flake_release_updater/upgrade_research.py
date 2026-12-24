"""Post-PR research pass: file `upgrade-followup` beads for upgrades that unblock work."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from .beads_check import check as check_beads
from .workflow_report import _safe_inline_code, _safe_text

LABEL = "upgrade-followup"
SECTION = "### Upgrade follow-up beads"
PROMPT_PATH = Path(__file__).with_name("upgrade_research_prompt.md")
# Markdown only documents the convention; this package and its tests only quote it.
MARKER_PATHSPEC = (".", ":(exclude)*.md", ":(exclude)scripts/flake-release-updater")
# The agent reads untrusted release notes, so it gets no publishing credentials.
WITHHELD_ENV = ("GH_TOKEN", "GITHUB_TOKEN", "DISCORD_WEBHOOK")
BEAD_ID = re.compile(r"[a-z][a-z0-9]*-[a-z0-9]+(?:\.[0-9]+)*")


def find_markers(repo: Path) -> list[str]:
    proc = subprocess.run(
        ["git", "grep", "-nIE", r"WAITING\([^)]+\)", "--", *MARKER_PATHSPEC],
        cwd=repo,
        capture_output=True,
        text=True,
        check=False,
    )
    # git grep exits 1 when nothing matches.
    if proc.returncode > 1:
        raise RuntimeError(f"git grep failed: {proc.stderr.strip()}")
    return proc.stdout.splitlines()


def build_prompt(markers: list[str], *, state_dir: Path, ids_path: Path) -> str:
    prompt = PROMPT_PATH.read_text(encoding="utf-8")
    prompt = prompt.replace("@STATE_DIR@", str(state_dir))
    prompt = prompt.replace("@IDS_FILE@", str(ids_path))
    return prompt.replace("@MARKERS@", "\n".join(markers) or "(none)")


def run_agent(repo: Path, prompt: str, *, model: str, thinking: str) -> None:
    command = ["pi", "--print", "--no-session"]
    if extension := os.environ.get("PI_OTEL_EXTENSION"):
        command += ["-e", extension]
    command += ["--model", model, "--thinking", thinking, prompt]
    env = {k: v for k, v in os.environ.items() if k not in WITHHELD_ENV}
    subprocess.run(command, cwd=repo, env=env, check=True, timeout=3000)


def listed_beads(repo: Path, ids_path: Path) -> list[tuple[str, str]]:
    """Return (id, title) for reported IDs that bd confirms carry the label."""
    if not ids_path.exists():
        return []
    ids = dict.fromkeys(ids_path.read_text(encoding="utf-8").split())
    if not ids:
        return []
    proc = subprocess.run(
        ["bd", "list", "--label", LABEL, "--all", "--limit", "0", "--json"],
        cwd=repo,
        capture_output=True,
        text=True,
        check=True,
        timeout=120,
    )
    titles = {bead["id"]: bead["title"] for bead in json.loads(proc.stdout)}
    return [(i, titles[i]) for i in ids if BEAD_ID.fullmatch(i) and i in titles]


def publish(repo: Path, body_path: Path, beads: list[tuple[str, str]]) -> None:
    body = body_path.read_text(encoding="utf-8").split(f"\n{SECTION}\n")[0].rstrip()
    lines = [
        f"- {_safe_inline_code(bead_id)} {_safe_text(title)}"
        for bead_id, title in beads[:50]
    ]
    body_path.write_text(
        "\n".join([body, "", SECTION, *lines]) + "\n", encoding="utf-8"
    )
    subprocess.run(
        ["gh", "pr", "edit", "chore/nix-update", "--body-file", str(body_path)],
        cwd=repo,
        check=True,
        timeout=120,
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--state-dir", type=Path, default=Path("/var/lib/dagu"))
    parser.add_argument("--model", required=True)
    parser.add_argument("--thinking", required=True)
    args = parser.parse_args(argv)

    ids_path = args.state_dir / "upgrade-beads.txt"
    ids_path.unlink(missing_ok=True)
    prompt = build_prompt(
        find_markers(args.repo), state_dir=args.state_dir, ids_path=ids_path
    )

    # The agent exits 0 even when it cannot reach bd, so probe on both sides of it.
    if not check_beads(args.repo, args.state_dir):
        return 1

    failure = None
    try:
        run_agent(args.repo, prompt, model=args.model, thinking=args.thinking)
    except (OSError, subprocess.SubprocessError) as error:
        failure = error

    if not check_beads(args.repo, args.state_dir):
        return 1

    # Beads filed before an agent failure are still worth listing.
    if beads := listed_beads(args.repo, ids_path):
        publish(args.repo, args.state_dir / "pr-body.md", beads)

    if failure:
        print(
            f"upgrade research agent failed: {type(failure).__name__}", file=sys.stderr
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
