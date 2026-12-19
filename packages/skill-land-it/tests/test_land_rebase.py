"""Deterministic temporary-repository tests for land-it rebase helper and skill."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

SKILL_ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = SKILL_ROOT / "scripts" / "land_rebase.py"


def git(cwd: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        text=True,
        capture_output=True,
        check=check,
    )


def run_helper(cwd: Path, *args: str) -> tuple[int, dict]:
    proc = subprocess.run(
        [sys.executable, str(SCRIPT_PATH), "--cwd", str(cwd), *args],
        text=True,
        capture_output=True,
        check=False,
    )
    payload = json.loads(proc.stdout)
    return proc.returncode, payload


def init_repo_pair(
    tmp_path: Path,
    *,
    remote_name: str = "upstream",
    base_branch: str = "release",
    task_branch: str = "feat/demo",
) -> tuple[Path, Path]:
    """Create a bare remote and a local clone with an initial base commit and task branch."""
    remote_dir = tmp_path / "remote.git"
    work_dir = tmp_path / "work"
    git(tmp_path, "init", "--bare", str(remote_dir))
    git(tmp_path, "clone", str(remote_dir), str(work_dir))

    git(work_dir, "config", "user.name", "Test User")
    git(work_dir, "config", "user.email", "test@example.com")
    git(work_dir, "remote", "rename", "origin", remote_name)

    git(work_dir, "checkout", "-b", base_branch)
    (work_dir / "base.txt").write_text("base v1\n", encoding="utf-8")
    git(work_dir, "add", "base.txt")
    git(work_dir, "commit", "-m", "chore: initial base")
    git(work_dir, "push", "-u", remote_name, base_branch)

    git(work_dir, "checkout", "-b", task_branch)
    (work_dir / "feature.txt").write_text("feature v1\n", encoding="utf-8")
    git(work_dir, "add", "feature.txt")
    git(work_dir, "commit", "-m", "feat: add feature v1")

    return remote_dir, work_dir


def push_remote_commit(
    tmp_path: Path,
    remote_dir: Path,
    branch: str,
    filename: str,
    content: str,
    message: str,
    clone_name: str = "other",
) -> str:
    """Push a commit to the bare remote from a separate clone."""
    other_dir = tmp_path / clone_name
    if not other_dir.exists():
        git(tmp_path, "clone", str(remote_dir), str(other_dir))
        git(other_dir, "config", "user.name", "Other User")
        git(other_dir, "config", "user.email", "other@example.com")
    git(other_dir, "fetch", "origin")
    git(other_dir, "checkout", "-B", branch, f"origin/{branch}")
    (other_dir / filename).write_text(content, encoding="utf-8")
    git(other_dir, "add", filename)
    git(other_dir, "commit", "-m", message)
    git(other_dir, "push", "origin", branch)
    return git(other_dir, "rev-parse", "HEAD").stdout.strip()


def test_clean_rebase_replays_all_task_commits_onto_latest_target(
    tmp_path: Path,
) -> None:
    remote_dir, work_dir = init_repo_pair(tmp_path)

    # Add a second task commit and push task branch to remote
    (work_dir / "feature2.txt").write_text("feature v2\n", encoding="utf-8")
    git(work_dir, "add", "feature2.txt")
    git(work_dir, "commit", "-m", "feat: add feature v2")
    git(work_dir, "push", "-u", "upstream", "feat/demo")
    pushed_oid = git(work_dir, "rev-parse", "HEAD").stdout.strip()

    # Advance remote target branch
    new_base_oid = push_remote_commit(
        tmp_path, remote_dir, "release", "base.txt", "base v2\n", "chore: advance base"
    )

    rc, res = run_helper(
        work_dir, "rebase", "--remote", "upstream", "--base", "release"
    )
    assert rc == 0
    assert res["ok"] is True
    assert res["status"] == "rebased"
    assert res["rebased"] is True
    assert res["commits_to_replay"] == 2
    assert res["target_oid"] == new_base_oid
    assert res["expected_remote_oid"] == pushed_oid
    assert res["push_mode"] == "lease"

    # Verify target is now an ancestor of HEAD and both task files + new base exist
    assert (
        git(
            work_dir, "merge-base", "--is-ancestor", new_base_oid, "HEAD", check=False
        ).returncode
        == 0
    )
    assert (work_dir / "base.txt").read_text(encoding="utf-8") == "base v2\n"
    assert (work_dir / "feature.txt").read_text(encoding="utf-8") == "feature v1\n"
    assert (work_dir / "feature2.txt").read_text(encoding="utf-8") == "feature v2\n"

    # Verify safe lease push succeeds when remote has not moved
    rc_plan, plan = run_helper(
        work_dir,
        "push-plan",
        "--remote",
        "upstream",
        "--branch",
        "feat/demo",
        "--expected-remote-oid",
        res["expected_remote_oid"],
        "--history-rewritten",
    )
    assert rc_plan == 0
    assert plan["push_mode"] == "lease"
    assert f"--force-with-lease=feat/demo:{pushed_oid}" in plan["command"]
    assert "--force" not in plan["command"]
    assert "-f" not in plan["command"]

    push_proc = subprocess.run(
        plan["command"], cwd=str(work_dir), text=True, capture_output=True
    )
    assert push_proc.returncode == 0, push_proc.stderr


def test_noop_when_already_up_to_date(tmp_path: Path) -> None:
    _, work_dir = init_repo_pair(tmp_path)

    rc, res = run_helper(
        work_dir, "rebase", "--remote", "upstream", "--base", "release"
    )
    assert rc == 0
    assert res["ok"] is True
    assert res["status"] == "up_to_date"
    assert res["rebased"] is False
    assert res["push_mode"] == "normal"

    rc_plan, plan = run_helper(
        work_dir, "push-plan", "--remote", "upstream", "--branch", "feat/demo"
    )
    assert rc_plan == 0
    assert plan["push_mode"] == "normal"
    assert plan["command"] == ["git", "push", "-u", "upstream", "HEAD:feat/demo"]


def test_conflict_stops_cleanly_with_resume_and_abort_instructions(
    tmp_path: Path,
) -> None:
    remote_dir, work_dir = init_repo_pair(tmp_path)

    # Modify base.txt on task branch and on remote base to force a conflict
    (work_dir / "base.txt").write_text("task change\n", encoding="utf-8")
    git(work_dir, "add", "base.txt")
    git(work_dir, "commit", "-m", "feat: edit base on task")

    push_remote_commit(
        tmp_path,
        remote_dir,
        "release",
        "base.txt",
        "remote change\n",
        "chore: edit base on remote",
    )

    rc, res = run_helper(
        work_dir, "rebase", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["ok"] is False
    assert res["status"] == "rebase_conflict"
    assert res["resume_command"] == "git rebase --continue"
    assert res["abort_command"] == "git rebase --abort"

    # Rebase state must be preserved (not auto-aborted or discarded)
    git_dir = work_dir / ".git"
    assert (git_dir / "rebase-merge").exists() or (git_dir / "rebase-apply").exists()

    # Subsequent preflight detects ongoing_operation
    rc2, res2 = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc2 == 1
    assert res2["status"] == "ongoing_operation"
    assert res2["operation"] == "rebase"


@pytest.mark.parametrize("dirty_kind", ["untracked", "unstaged", "staged"])
def test_dirty_worktree_fails_safely_without_stashing(
    tmp_path: Path, dirty_kind: str
) -> None:
    _, work_dir = init_repo_pair(tmp_path)

    if dirty_kind == "untracked":
        (work_dir / "untracked.txt").write_text("keep me\n", encoding="utf-8")
    elif dirty_kind == "unstaged":
        (work_dir / "feature.txt").write_text("dirty edit\n", encoding="utf-8")
    else:
        (work_dir / "staged.txt").write_text("staged edit\n", encoding="utf-8")
        git(work_dir, "add", "staged.txt")

    rc, res = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["ok"] is False
    assert res["status"] == "dirty_worktree"
    assert len(res["dirty_entries"]) >= 1
    # Verify no stash was created
    assert git(work_dir, "stash", "list").stdout.strip() == ""


def test_detached_head_fails_safely(tmp_path: Path) -> None:
    _, work_dir = init_repo_pair(tmp_path)
    git(work_dir, "checkout", "--detach", "HEAD")

    rc, res = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["status"] == "detached_head"


def test_jj_repo_detected_safely(tmp_path: Path) -> None:
    _, work_dir = init_repo_pair(tmp_path)
    (work_dir / ".jj").mkdir()

    rc, res = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["status"] == "jj_repository"


def test_protected_or_target_branch_refused(tmp_path: Path) -> None:
    _, work_dir = init_repo_pair(tmp_path)
    git(work_dir, "checkout", "release")

    rc, res = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["status"] == "protected_branch"


def test_missing_remote_and_missing_base(tmp_path: Path) -> None:
    _, work_dir = init_repo_pair(tmp_path)

    rc1, res1 = run_helper(
        work_dir, "preflight", "--remote", "nonexistent", "--base", "release"
    )
    assert rc1 == 1
    assert res1["status"] == "missing_remote"

    rc2, res2 = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "no-such-base"
    )
    assert rc2 == 1
    assert res2["status"] == "missing_target_base"


def test_upstream_divergence_fails_safely(tmp_path: Path) -> None:
    remote_dir, work_dir = init_repo_pair(tmp_path)
    git(work_dir, "push", "-u", "upstream", "feat/demo")

    # Collaborator pushes another commit to the same remote task branch
    collab_oid = push_remote_commit(
        tmp_path,
        remote_dir,
        "feat/demo",
        "collab.txt",
        "collaborator work\n",
        "feat: collaborator commit",
        clone_name="collab",
    )

    rc, res = run_helper(
        work_dir, "preflight", "--remote", "upstream", "--base", "release"
    )
    assert rc == 1
    assert res["ok"] is False
    assert res["status"] == "upstream_diverged"
    assert res["upstream_oid"] == collab_oid


def test_lease_push_rejected_when_remote_moves_after_preflight(tmp_path: Path) -> None:
    remote_dir, work_dir = init_repo_pair(tmp_path)
    git(work_dir, "push", "-u", "upstream", "feat/demo")
    original_remote_oid = git(work_dir, "rev-parse", "HEAD").stdout.strip()

    # Advance target and rebase cleanly
    push_remote_commit(
        tmp_path, remote_dir, "release", "base.txt", "base v2\n", "chore: advance base"
    )
    rc, res = run_helper(
        work_dir, "rebase", "--remote", "upstream", "--base", "release"
    )
    assert rc == 0
    assert res["expected_remote_oid"] == original_remote_oid

    # Collaborator pushes to feat/demo AFTER our rebase but BEFORE our push
    collab_oid = push_remote_commit(
        tmp_path,
        remote_dir,
        "feat/demo",
        "collab.txt",
        "collaborator work\n",
        "feat: collaborator race commit",
        clone_name="collab_race",
    )

    _, plan = run_helper(
        work_dir,
        "push-plan",
        "--remote",
        "upstream",
        "--branch",
        "feat/demo",
        "--expected-remote-oid",
        original_remote_oid,
        "--history-rewritten",
    )
    push_proc = subprocess.run(
        plan["command"], cwd=str(work_dir), text=True, capture_output=True
    )
    assert push_proc.returncode != 0

    # Remote branch still points to collaborator's commit
    remote_head = git(remote_dir, "rev-parse", "refs/heads/feat/demo").stdout.strip()
    assert remote_head == collab_oid


def test_package_integrity() -> None:
    skill_md = (SKILL_ROOT / "SKILL.md").read_text(encoding="utf-8")
    ref_md = SKILL_ROOT / "references" / "rebase-workflow.md"
    assert ref_md.is_file()
    assert SCRIPT_PATH.is_file()
    assert "references/rebase-workflow.md" in skill_md
    assert "python3 scripts/land_rebase.py" in skill_md
