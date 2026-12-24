"""Tests for the upgrade follow-up research pass, with stubbed pi, bd and gh."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest
from flake_release_updater import upgrade_research

REPO_ROOT = Path(__file__).resolve().parents[3]


def _stub(path: Path, script: str) -> None:
    path.write_text(f"#!{shutil.which('bash')}\n{script}\n", encoding="utf-8")
    path.chmod(0o755)


@pytest.fixture
def sandbox(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    repo, state, stubs = (tmp_path / name for name in ("repo", "state", "bin"))
    for directory in (repo, state, stubs):
        directory.mkdir()
    subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
    (repo / "a.nix").write_text("# WAITING(foo >= 2.0): use bar\n", encoding="utf-8")
    (repo / "notes.md").write_text("WAITING(doc): example only\n", encoding="utf-8")
    subprocess.run(["git", "add", "."], cwd=repo, check=True)
    (state / "pr-body.md").write_text("Update body\n", encoding="utf-8")

    beads = [{"id": "nix-ab1", "title": "Use bar from foo 2.0"}]
    _stub(stubs / "bd", f"printf '%s' '{json.dumps(beads)}'")
    _stub(stubs / "gh", f'echo "$@" >> "{state}/gh-calls"')
    _stub(
        stubs / "pi",
        f"""printf '%s' "${{@: -1}}" > "{state}/prompt"
echo "${{GH_TOKEN-unset}} ${{DISCORD_WEBHOOK-unset}}" > "{state}/agent-env"
printf '%s' "${{BEAD_IDS-}}" > "{state}/upgrade-beads.txt"
exit "${{PI_EXIT:-0}}" """,
    )
    monkeypatch.setenv("PATH", str(stubs), prepend=":")
    monkeypatch.setenv("GH_TOKEN", "synthetic")
    monkeypatch.setenv("DISCORD_WEBHOOK", "synthetic")
    return tmp_path


def _run(sandbox: Path) -> int:
    return upgrade_research.main(
        [
            "--repo",
            str(sandbox / "repo"),
            "--state-dir",
            str(sandbox / "state"),
            "--model",
            "m",
            "--thinking",
            "low",
        ]
    )


def test_lists_only_verified_labelled_beads_once(
    sandbox: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    state = sandbox / "state"
    monkeypatch.setenv("BEAD_IDS", "nix-ab1\nnix-ab1\nnix-unlabelled\n")

    assert _run(sandbox) == 0
    assert _run(sandbox) == 0

    assert (state / "pr-body.md").read_text(encoding="utf-8") == (
        "Update body\n\n### Upgrade follow-up beads\n- `nix-ab1` Use bar from foo 2.0\n"
    )
    assert "pr edit chore/nix-update --body-file" in (state / "gh-calls").read_text()
    prompt = (state / "prompt").read_text(encoding="utf-8")
    assert "a.nix:1:# WAITING(foo >= 2.0): use bar" in prompt
    assert "example only" not in prompt
    assert "@" not in prompt.split("```text")[0]
    assert (state / "agent-env").read_text().split() == ["unset", "unset"]


def test_no_beads_leaves_pr_untouched(sandbox: Path) -> None:
    assert _run(sandbox) == 0
    assert not (sandbox / "state" / "gh-calls").exists()


def test_agent_failure_still_lists_filed_beads(
    sandbox: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("BEAD_IDS", "nix-ab1")
    monkeypatch.setenv("PI_EXIT", "1")

    assert _run(sandbox) == 1
    assert "nix-ab1" in (sandbox / "state" / "pr-body.md").read_text()


def test_repository_markers_follow_convention() -> None:
    """Runs against the flake source, which has no .git directory."""
    strict = r"WAITING\([A-Za-z0-9._+-]+( (>=|>) [0-9][A-Za-z0-9._-]*)?\): \S"
    excluded = REPO_ROOT / "scripts" / "flake-release-updater"
    proc = subprocess.run(
        ["grep", "-rnIE", "--exclude=*.md", "--exclude-dir=.git", r"WAITING\(", "."],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    lines = [
        line
        for line in proc.stdout.splitlines()
        if not (REPO_ROOT / line.split(":")[0]).is_relative_to(excluded)
    ]
    assert lines
    assert not [line for line in lines if not re.search(strict, line)]


def test_unreachable_beads_fails_before_the_agent_runs(
    sandbox: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    _stub(sandbox / "bin" / "bd", "echo 'Error: down' >&2; exit 1")
    monkeypatch.setattr("time.sleep", lambda _: None)

    assert _run(sandbox) == 1
    assert not (sandbox / "state" / "prompt").exists()
    assert "Error: down" in (sandbox / "state" / "beads-failure.txt").read_text()
