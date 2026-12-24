#!/usr/bin/env python3
"""Deterministic unit & real-git tests for wrap-up's cleanup_worktree.py helper."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

SCRIPT_PATH = Path(__file__).resolve().parent.parent / "scripts" / "cleanup_worktree.py"
SPEC = importlib.util.spec_from_file_location("cleanup_worktree", SCRIPT_PATH)
assert SPEC and SPEC.loader
MOD = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = MOD
SPEC.loader.exec_module(MOD)


def git(cwd: Path, *args: str) -> str:
    proc = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        check=True,
    )
    return proc.stdout.strip()


def init_repo(repo_dir: Path) -> None:
    repo_dir.mkdir(parents=True, exist_ok=True)
    git(repo_dir, "init", "-b", "main")
    git(repo_dir, "config", "user.email", "test@example.com")
    git(repo_dir, "config", "user.name", "Test User")
    (repo_dir / "README.md").write_text("hello\n", encoding="utf-8")
    git(repo_dir, "add", "README.md")
    git(repo_dir, "commit", "-m", "initial")


def make_pr_json(
    *,
    number: int = 42,
    state: str = "MERGED",
    head_ref: str = "feat/test",
    head_oid: str = "0" * 40,
    base_ref: str = "main",
) -> dict[str, Any]:
    return {
        "number": number,
        "url": f"https://github.com/org/repo/pull/{number}",
        "state": state,
        "mergedAt": "2026-12-15T20:00:00Z" if state == "MERGED" else None,
        "headRefName": head_ref,
        "headRefOid": head_oid,
        "baseRefName": base_ref,
    }


def make_hybrid_runner(
    gh_result: MOD.CommandResult,
) -> MOD.CommandRunner:
    """Mock `gh` commands while executing real `git` commands."""

    def runner(args: list[str], cwd: str | Path | None = None) -> MOD.CommandResult:
        if args and args[0] == "gh":
            return gh_result
        return MOD.default_runner(args, cwd=cwd)

    return runner


class CleanupWorktreeTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name).resolve()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _setup_repo_with_worktree(
        self,
        *,
        repo_name: str = "repo",
        wt_name: str = "wt-feat",
        branch: str = "feat/test",
        merge_into_main: bool = True,
    ) -> tuple[Path, Path, str]:
        repo_dir = self.tmp_path / repo_name
        wt_dir = self.tmp_path / wt_name
        init_repo(repo_dir)
        git(repo_dir, "worktree", "add", "-b", branch, str(wt_dir), "main")
        (wt_dir / "feature.txt").write_text("feature\n", encoding="utf-8")
        git(wt_dir, "add", "feature.txt")
        git(wt_dir, "commit", "-m", "add feature")
        head_oid = git(wt_dir, "rev-parse", "HEAD")
        if merge_into_main:
            git(repo_dir, "merge", "--ff-only", branch)
        return repo_dir, wt_dir, head_oid

    def test_no_pr_unmodified_branch_is_cleaned(self) -> None:
        repo_dir = self.tmp_path / "nopr"
        wt_dir = self.tmp_path / "nopr-wt"
        init_repo(repo_dir)
        git(repo_dir, "worktree", "add", "-b", "feat/none", str(wt_dir), "main")
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )
        outcome = MOD.run_cleanup(
            branch="feat/none", cwd=wt_dir, process_cwd=wt_dir, runner=runner
        )
        self.assertEqual(outcome.status, "cleaned", outcome.message)
        self.assertEqual(outcome.pr_state, "NO_PR")
        self.assertFalse(wt_dir.exists())
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/none"
        )
        self.assertFalse(exists)

    def test_no_pr_no_remote_repo_uses_current_branch(self) -> None:
        repo_dir, wt_dir, _ = self._setup_repo_with_worktree(merge_into_main=True)
        runner = make_hybrid_runner(
            MOD.CommandResult(
                1, "", "none of the git remotes configured point to a known GitHub host"
            )
        )
        outcome = MOD.run_cleanup(cwd=wt_dir, process_cwd=wt_dir, runner=runner)
        self.assertEqual(outcome.status, "cleaned", outcome.message)
        self.assertFalse(wt_dir.exists())

    def test_no_pr_unmerged_commits_are_blocked(self) -> None:
        repo_dir, wt_dir, _ = self._setup_repo_with_worktree(merge_into_main=False)
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )
        outcome = MOD.run_cleanup(cwd=wt_dir, process_cwd=wt_dir, runner=runner)
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "unmerged_commits")
        self.assertTrue(wt_dir.exists())

    def test_no_pr_dirty_worktree_is_blocked(self) -> None:
        repo_dir, wt_dir, _ = self._setup_repo_with_worktree(merge_into_main=True)
        (wt_dir / "scratch.txt").write_text("x\n", encoding="utf-8")
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )
        outcome = MOD.run_cleanup(cwd=wt_dir, process_cwd=wt_dir, runner=runner)
        self.assertEqual(outcome.reason, "dirty_worktree")
        self.assertTrue(wt_dir.exists())

    def test_no_pr_on_base_branch_is_blocked(self) -> None:
        repo_dir = self.tmp_path / "base"
        init_repo(repo_dir)
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )
        outcome = MOD.run_cleanup(cwd=repo_dir, process_cwd=repo_dir, runner=runner)
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "pr_not_found")

    def test_open_pr_is_blocked(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="OPEN", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "pr_not_merged")
        self.assertEqual(outcome.exit_code, 2)
        self.assertTrue(wt_dir.exists())
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/test"
        )
        self.assertTrue(exists)

    def test_closed_pr_is_blocked(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="CLOSED", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "pr_not_merged")
        self.assertEqual(outcome.exit_code, 2)
        self.assertTrue(wt_dir.exists())

    def test_merged_pr_removes_worktree_and_branch(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "cleaned")
        self.assertEqual(outcome.exit_code, 0)
        self.assertTrue(outcome.worktree_removed)
        self.assertTrue(outcome.branch_deleted)
        self.assertFalse(outcome.branch_delete_force)
        self.assertFalse(wt_dir.exists())
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/test"
        )
        self.assertFalse(exists)

    def _bead_runner(
        self, head_oid: str, *, state: str = "MERGED", close_rc: int = 0, sticks=True
    ):
        """Fake `gh` and `bd`, real `git`; return (runner, call log)."""
        calls: list[tuple[list[str], str]] = []
        bead = {"status": "in_progress"}
        gh = MOD.CommandResult(
            0, json.dumps(make_pr_json(state=state, head_oid=head_oid)), ""
        )
        inner = make_hybrid_runner(gh)

        def runner(args, cwd=None):
            calls.append((list(args), str(cwd)))
            if args[0] != "bd":
                return inner(args, cwd=cwd)
            if args[1] == "show":
                return MOD.CommandResult(0, json.dumps([bead]), "")
            if close_rc == 0 and sticks:
                bead["status"] = "closed"
            return MOD.CommandResult(close_rc, "", "server unreachable")

        return runner, calls

    def test_bead_is_closed_from_worktree_before_cleanup(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        runner, calls = self._bead_runner(head_oid)
        outcome = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            close_bead=["nix-abc"],
            runner=runner,
        )
        self.assertEqual(outcome.status, "cleaned", outcome.message)
        self.assertEqual(outcome.closed_beads, ["nix-abc"])
        argvs = [argv for argv, _ in calls]
        close = [
            "bd",
            "close",
            "nix-abc",
            "--reason",
            "Merged in https://github.com/org/repo/pull/42",
        ]
        remove = ["git", "worktree", "remove", str(wt_dir)]
        self.assertLess(argvs.index(close), argvs.index(remove))
        self.assertEqual(calls[argvs.index(close)][1], str(wt_dir))

    def test_failed_or_unverified_bead_close_prevents_cleanup(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        for kwargs in ({"close_rc": 1}, {"sticks": False}):
            runner, _ = self._bead_runner(head_oid, **kwargs)
            outcome = MOD.run_cleanup(
                pr_ref="42",
                cwd=repo_dir,
                process_cwd=repo_dir,
                close_bead=["nix-abc"],
                runner=runner,
            )
            self.assertEqual(outcome.reason, "bead_close_failed", kwargs)
            self.assertEqual(outcome.exit_code, 2)
            self.assertTrue(wt_dir.exists())
            _, exists, _ = MOD.resolve_local_branch_oid(
                MOD.default_runner, repo_dir, "feat/test"
            )
            self.assertTrue(exists)

    def test_bead_is_left_alone_unless_cleanup_is_verified(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        for state, dry_run in (("OPEN", False), ("MERGED", True)):
            runner, calls = self._bead_runner(head_oid, state=state)
            MOD.run_cleanup(
                pr_ref="42",
                cwd=repo_dir,
                process_cwd=repo_dir,
                close_bead=["nix-abc"],
                dry_run=dry_run,
                runner=runner,
            )
            self.assertFalse([a for a, _ in calls if a[0] == "bd"])
        self.assertTrue(wt_dir.exists())

    def test_bead_close_without_pr_is_blocked(self) -> None:
        repo_dir, wt_dir, _ = self._setup_repo_with_worktree()
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )
        outcome = MOD.run_cleanup(
            cwd=wt_dir, process_cwd=wt_dir, close_bead=["nix-abc"], runner=runner
        )
        self.assertEqual(outcome.reason, "bead_close_requires_merged_pr")
        self.assertTrue(wt_dir.exists())

    def _no_pr_bead_runner(self):
        calls: list[list[str]] = []
        bead = {"status": "in_progress"}
        inner = make_hybrid_runner(
            MOD.CommandResult(1, "", "no pull requests found for branch")
        )

        def runner(args, cwd=None):
            calls.append(list(args))
            if args[0] != "bd":
                return inner(args, cwd=cwd)
            if args[1] == "close":
                bead["status"] = "closed"
            return MOD.CommandResult(0, json.dumps([bead]), "")

        return runner, calls

    def test_bead_without_pr_closes_with_explicit_reason(self) -> None:
        _, wt_dir, _ = self._setup_repo_with_worktree()
        runner, calls = self._no_pr_bead_runner()
        outcome = MOD.run_cleanup(
            cwd=wt_dir,
            process_cwd=wt_dir,
            close_bead=["nix-abc"],
            close_reason="Research complete",
            runner=runner,
        )
        self.assertEqual(outcome.status, "cleaned", outcome.message)
        self.assertEqual(outcome.closed_beads, ["nix-abc"])
        close = ["bd", "close", "nix-abc", "--reason", "Research complete"]
        remove = ["git", "worktree", "remove", str(wt_dir)]
        self.assertLess(calls.index(close), calls.index(remove))

    def test_bead_without_pr_stays_open_when_work_would_be_lost(self) -> None:
        _, wt_dir, _ = self._setup_repo_with_worktree(merge_into_main=False)
        runner, calls = self._no_pr_bead_runner()
        outcome = MOD.run_cleanup(
            cwd=wt_dir,
            process_cwd=wt_dir,
            close_bead=["nix-abc"],
            close_reason="Research complete",
            runner=runner,
        )
        self.assertEqual(outcome.reason, "unmerged_commits")
        self.assertFalse([a for a in calls if a[0] == "bd"])
        self.assertTrue(wt_dir.exists())

    def test_close_reason_is_rejected_for_merged_pr(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree()
        runner, calls = self._bead_runner(head_oid)
        outcome = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            close_bead=["nix-abc"],
            close_reason="Research complete",
            runner=runner,
        )
        self.assertEqual(outcome.reason, "close_reason_with_merged_pr")
        self.assertFalse([a for a, _ in calls if a[0] == "bd"])
        self.assertTrue(wt_dir.exists())

    def test_newer_local_commit_after_merge_is_refused(self) -> None:
        repo_dir, wt_dir, merged_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        # Developer commits new work after the PR was merged
        (wt_dir / "new-work.txt").write_text("unmerged\n", encoding="utf-8")
        git(wt_dir, "add", "new-work.txt")
        git(wt_dir, "commit", "-m", "post-merge local work")
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=merged_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "head_oid_mismatch")
        self.assertEqual(outcome.exit_code, 2)
        self.assertTrue(wt_dir.exists())
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/test"
        )
        self.assertTrue(exists)

    def test_squashed_or_rebased_branch_with_verified_oid_uses_cas_delete(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=False
        )
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        # Dry-run accurately previews update-ref -d
        dry = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, dry_run=True, runner=runner
        )
        self.assertEqual(dry.status, "dry_run")
        self.assertTrue(dry.branch_delete_force)
        self.assertTrue(
            any("update-ref -d refs/heads/feat/test" in c for c in dry.planned_commands)
        )

        # Live run removes worktree and CAS-deletes branch
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "cleaned")
        self.assertEqual(outcome.exit_code, 0)
        self.assertTrue(outcome.worktree_removed)
        self.assertTrue(outcome.branch_deleted)
        self.assertTrue(outcome.branch_delete_force)
        self.assertFalse(wt_dir.exists())
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/test"
        )
        self.assertFalse(exists)

    def test_dirty_worktree_is_blocked(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        (wt_dir / "uncommitted.txt").write_text("wip\n", encoding="utf-8")
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "dirty_worktree")
        self.assertEqual(outcome.exit_code, 2)
        self.assertTrue(wt_dir.exists())

    def _merged_runner(self, head_oid: str):
        return make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )

    def test_ignored_only_worktree_is_removed(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        exclude = repo_dir / ".git" / "info" / "exclude"
        exclude.write_text(".env\nbuild/\n", encoding="utf-8")
        (wt_dir / ".env").write_text("SECRET=1\n", encoding="utf-8")
        (wt_dir / "build").mkdir()
        (wt_dir / "build" / "out.bin").write_text("x\n", encoding="utf-8")

        outcome = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            runner=self._merged_runner(head_oid),
        )
        self.assertEqual(outcome.status, "cleaned")
        self.assertEqual(outcome.exit_code, 0)
        self.assertTrue(outcome.worktree_removed)
        self.assertTrue(outcome.branch_deleted)
        self.assertFalse(wt_dir.exists())

    def test_ignored_files_do_not_mask_dirty_state(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        (repo_dir / ".git" / "info" / "exclude").write_text(".env\n", encoding="utf-8")
        (wt_dir / ".env").write_text("SECRET=1\n", encoding="utf-8")
        (wt_dir / "scratch.txt").write_text("wip\n", encoding="utf-8")

        outcome = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            runner=self._merged_runner(head_oid),
        )
        self.assertEqual(outcome.reason, "dirty_worktree")
        self.assertEqual(outcome.exit_code, 2)
        self.assertTrue((wt_dir / ".env").exists())

    def test_staged_change_is_blocked(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        (wt_dir / "staged.txt").write_text("wip\n", encoding="utf-8")
        git(wt_dir, "add", "staged.txt")

        outcome = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            runner=self._merged_runner(head_oid),
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "dirty_worktree")
        self.assertTrue(wt_dir.exists())

    def test_ignored_only_worktree_with_unmerged_pr_is_blocked(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        (repo_dir / ".git" / "info" / "exclude").write_text(".env\n", encoding="utf-8")
        (wt_dir / ".env").write_text("SECRET=1\n", encoding="utf-8")
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="OPEN", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertTrue((wt_dir / ".env").exists())

    def test_cleanup_with_physical_cwd_inside_and_main_cwd_override(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        # Even if caller passes --cwd=repo_dir while physical process_cwd is inside wt_dir
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=wt_dir, prune=True, runner=runner
        )
        self.assertEqual(outcome.status, "cleaned")
        self.assertTrue(outcome.cwd_in_worktree)
        self.assertTrue(outcome.branch_deleted)
        self.assertTrue(outcome.pruned)
        self.assertFalse(wt_dir.exists())

    def test_wrong_or_unrecognized_explicit_worktree_blocked(self) -> None:
        repo_dir, wt1, head_oid = self._setup_repo_with_worktree(
            wt_name="wt-1", branch="feat/test", merge_into_main=True
        )
        wt2 = self.tmp_path / "wt-2"
        git(repo_dir, "worktree", "add", "-b", "feat/other", str(wt2), "main")
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        # Explicit --worktree pointing to wt2 (wrong branch) must fail and preserve BOTH
        mismatch = MOD.run_cleanup(
            pr_ref="42",
            worktree=str(wt2),
            cwd=repo_dir,
            process_cwd=repo_dir,
            runner=runner,
        )
        self.assertEqual(mismatch.status, "blocked")
        self.assertEqual(mismatch.reason, "worktree_branch_mismatch")
        self.assertEqual(mismatch.exit_code, 2)
        self.assertTrue(wt1.exists())
        self.assertTrue(wt2.exists())

        # Unrecognized --worktree must fail and NOT degrade to branch-only deletion
        missing = MOD.run_cleanup(
            pr_ref="42",
            worktree=str(self.tmp_path / "does-not-exist"),
            cwd=repo_dir,
            process_cwd=repo_dir,
            runner=runner,
        )
        self.assertEqual(missing.status, "blocked")
        self.assertEqual(missing.reason, "worktree_not_found")
        self.assertEqual(missing.exit_code, 2)
        _, exists, _ = MOD.resolve_local_branch_oid(
            MOD.default_runner, repo_dir, "feat/test"
        )
        self.assertTrue(exists)

    def test_locked_worktree_is_blocked_before_mutation(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        git(repo_dir, "worktree", "lock", str(wt_dir))
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, dry_run=True, runner=runner
        )
        self.assertEqual(outcome.status, "blocked")
        self.assertEqual(outcome.reason, "worktree_locked")
        self.assertEqual(outcome.exit_code, 2)

    def test_cleanup_inside_worktree_with_spaces(self) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            repo_name="my repo with spaces",
            wt_name="my worktree with spaces ",
            merge_into_main=True,
        )
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        with contextlib.chdir(wt_dir):
            clean_outcome = MOD.run_cleanup(pr_ref="42", runner=runner)
        self.assertEqual(clean_outcome.status, "cleaned")
        self.assertEqual(clean_outcome.exit_code, 0)
        self.assertFalse(wt_dir.exists())

    def test_idempotent_repeat_run_succeeds_even_with_unrelated_dirty_main(
        self,
    ) -> None:
        repo_dir, wt_dir, head_oid = self._setup_repo_with_worktree(
            merge_into_main=True
        )
        runner = make_hybrid_runner(
            MOD.CommandResult(
                0, json.dumps(make_pr_json(state="MERGED", head_oid=head_oid)), ""
            )
        )
        first = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(first.status, "cleaned")

        # Edit an unrelated file in main_repo; repeat run should still be already_clean
        (repo_dir / "unrelated.txt").write_text("wip\n", encoding="utf-8")
        second = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(second.status, "already_clean")
        self.assertEqual(second.exit_code, 0)

        # Dry-run with --prune on already_clean previews git fetch --prune
        dry_prune = MOD.run_cleanup(
            pr_ref="42",
            cwd=repo_dir,
            process_cwd=repo_dir,
            dry_run=True,
            prune=True,
            runner=runner,
        )
        self.assertEqual(dry_prune.status, "dry_run")
        self.assertEqual(dry_prune.planned_commands, ["git fetch --prune"])

    def test_bare_repo_is_blocked(self) -> None:
        bare_dir = self.tmp_path / "bare.git"
        git(self.tmp_path, "init", "--bare", "-b", "main", str(bare_dir))
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=bare_dir, process_cwd=bare_dir, runner=MOD.default_runner
        )
        # Bare repo has no working tree (git rev-parse --show-toplevel fails -> exit 4)
        self.assertEqual(outcome.exit_code, 4)

    def test_gh_error_and_os_error_return_exit_4(self) -> None:
        repo_dir = self.tmp_path / "err-repo"
        init_repo(repo_dir)
        # Generic "not found" (e.g. repo access error) must be exit 4, not pr_not_found
        runner = make_hybrid_runner(
            MOD.CommandResult(1, "", "HTTP 404: Repository not found")
        )
        outcome = MOD.run_cleanup(
            pr_ref="42", cwd=repo_dir, process_cwd=repo_dir, runner=runner
        )
        self.assertEqual(outcome.status, "error")
        self.assertEqual(outcome.reason, "gh_error")
        self.assertEqual(outcome.exit_code, 4)

        # Missing executable in default_runner returns CommandResult(127, ...) without raising
        res = MOD.default_runner(["nonexistent-binary-xyz-12345"])
        self.assertEqual(res.returncode, 127)
        self.assertTrue(res.stderr)

    def test_cli_outputs_valid_json(self) -> None:
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = MOD.main(["--cwd", str(self.tmp_path)])
        self.assertEqual(code, 4)
        data = json.loads(buf.getvalue())
        self.assertEqual(data["status"], "error")
        self.assertEqual(data["reason"], "not_a_git_repo")


if __name__ == "__main__":
    unittest.main()
