#!/usr/bin/env python3
"""Deterministic preflight, rebase, and safe-push helper for the land-it skill.

Subcommands:
  preflight  Validate repo state, fetch target/upstream, and emit JSON status.
  rebase     Run preflight, then replay all task commits onto <remote>/<base>.
  push-plan  Compute a safe push command (normal or explicit-OID lease).
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path
from typing import Any

PROTECTED_BRANCHES = frozenset({"main", "master", "develop", "trunk"})


def run_git(
    args: list[str],
    cwd: Path,
    check: bool = False,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        text=True,
        capture_output=True,
        check=check,
    )


def git_stdout(args: list[str], cwd: Path) -> str | None:
    proc = run_git(args, cwd)
    if proc.returncode != 0:
        return None
    return proc.stdout.strip()


def resolve_git_dir(cwd: Path) -> Path | None:
    raw = git_stdout(["rev-parse", "--git-dir"], cwd)
    if not raw:
        return None
    path = Path(raw)
    return path if path.is_absolute() else (cwd / path).resolve()


def detect_ongoing_operation(git_dir: Path) -> str | None:
    checks = [
        ("rebase-merge", "rebase"),
        ("rebase-apply", "rebase"),
        ("MERGE_HEAD", "merge"),
        ("CHERRY_PICK_HEAD", "cherry-pick"),
        ("REVERT_HEAD", "revert"),
        ("BISECT_LOG", "bisect"),
    ]
    for marker, name in checks:
        if (git_dir / marker).exists():
            return name
    return None


def get_dirty_entries(cwd: Path) -> list[str]:
    proc = run_git(["status", "--porcelain"], cwd)
    if proc.returncode != 0:
        return []
    return [line for line in proc.stdout.splitlines() if line.strip()]


def is_jj_repo(cwd: Path) -> bool:
    top = git_stdout(["rev-parse", "--show-toplevel"], cwd)
    root = Path(top) if top else cwd
    return (root / ".jj").is_dir()


def fail(code: str, message: str, **extra: Any) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "ok": False,
        "status": code,
        "message": message,
    }
    payload.update(extra)
    return payload


def preflight(
    cwd: Path,
    remote: str,
    base: str,
    *,
    allow_protected: bool = False,
    fetch: bool = True,
) -> dict[str, Any]:
    git_dir = resolve_git_dir(cwd)
    if git_dir is None:
        return fail(
            "not_a_git_repo", "Current directory is not inside a Git repository."
        )

    if is_jj_repo(cwd):
        return fail(
            "jj_repository",
            "Jujutsu (.jj) repository detected; use jj git fetch and jj rebase -d <remote>/<base> instead of git rebase.",
        )

    ongoing = detect_ongoing_operation(git_dir)
    if ongoing is not None:
        return fail(
            "ongoing_operation",
            f"An unfinished Git {ongoing} is in progress. Complete or abort it before running land-it.",
            operation=ongoing,
        )

    branch = git_stdout(["symbolic-ref", "--quiet", "--short", "HEAD"], cwd)
    if not branch:
        return fail(
            "detached_head",
            "HEAD is detached. Check out a named task branch before rebasing.",
        )

    dirty = get_dirty_entries(cwd)
    if dirty:
        return fail(
            "dirty_worktree",
            "Working tree has uncommitted or untracked changes. Commit or resolve them manually; never auto-stash or discard edits.",
            dirty_entries=dirty,
        )

    if branch == base or (not allow_protected and branch in PROTECTED_BRANCHES):
        return fail(
            "protected_branch",
            f"Refusing to rebase shared/protected branch '{branch}'. Switch to a task branch first.",
            branch=branch,
            base=base,
        )

    remote_url = git_stdout(["remote", "get-url", remote], cwd)
    if not remote_url:
        return fail(
            "missing_remote",
            f"Remote '{remote}' is not configured.",
            remote=remote,
        )

    if fetch:
        fetch_target = run_git(["fetch", "--prune", remote, base], cwd)
        if fetch_target.returncode != 0:
            return fail(
                "missing_target_base",
                f"Failed to fetch base branch '{base}' from remote '{remote}'.",
                remote=remote,
                base=base,
                stderr=fetch_target.stderr.strip(),
            )

    target_ref = f"{remote}/{base}"
    target_oid = git_stdout(
        ["rev-parse", "--verify", f"refs/remotes/{target_ref}"], cwd
    )
    if not target_oid:
        return fail(
            "missing_target_base",
            f"Target ref '{target_ref}' does not exist locally.",
            remote=remote,
            base=base,
        )

    head_oid = git_stdout(["rev-parse", "HEAD"], cwd)
    if not head_oid:
        return fail("missing_head", "Could not resolve HEAD commit.")

    # Check task branch upstream if configured
    upstream_ref = git_stdout(
        ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], cwd
    )
    upstream_oid: str | None = None
    upstream_remote: str | None = None
    upstream_branch: str | None = None
    if upstream_ref and "/" in upstream_ref:
        upstream_remote, upstream_branch = upstream_ref.split("/", 1)
        if fetch:
            # Refresh upstream tracking ref without failing if remote branch was deleted
            run_git(["fetch", "--prune", upstream_remote, upstream_branch], cwd)
        upstream_oid = git_stdout(
            ["rev-parse", "--verify", f"refs/remotes/{upstream_ref}"], cwd
        )
        if upstream_oid:
            # Fail if remote task branch has commits not in local HEAD
            is_ancestor = run_git(
                ["merge-base", "--is-ancestor", upstream_oid, head_oid], cwd
            )
            if is_ancestor.returncode != 0:
                return fail(
                    "upstream_diverged",
                    f"Remote tracking branch '{upstream_ref}' ({upstream_oid[:12]}) has commits not present in local '{branch}'. "
                    "Inspect collaborator/remote changes before rewriting history.",
                    branch=branch,
                    upstream_ref=upstream_ref,
                    upstream_oid=upstream_oid,
                    head_oid=head_oid,
                )

    already_based = (
        run_git(["merge-base", "--is-ancestor", target_oid, head_oid], cwd).returncode
        == 0
    )
    ahead_count_raw = git_stdout(
        ["rev-list", "--count", f"{target_oid}..{head_oid}"], cwd
    )
    ahead_count = (
        int(ahead_count_raw) if ahead_count_raw and ahead_count_raw.isdigit() else 0
    )

    if already_based:
        status = "up_to_date"
        push_mode = "normal"
    else:
        status = "rebase_needed"
        push_mode = "lease" if upstream_oid else "normal"

    return {
        "ok": True,
        "status": status,
        "branch": branch,
        "remote": remote,
        "base": base,
        "target_ref": target_ref,
        "target_oid": target_oid,
        "head_oid": head_oid,
        "upstream_ref": upstream_ref,
        "expected_remote_oid": upstream_oid,
        "commits_to_replay": ahead_count,
        "push_mode": push_mode,
    }


def do_rebase(
    cwd: Path,
    remote: str,
    base: str,
    *,
    allow_protected: bool = False,
) -> dict[str, Any]:
    check = preflight(cwd, remote, base, allow_protected=allow_protected, fetch=True)
    if not check["ok"]:
        return check

    if check["status"] == "up_to_date":
        return {
            **check,
            "rebased": False,
            "new_head_oid": check["head_oid"],
            "message": f"Branch '{check['branch']}' is already based on latest '{check['target_ref']}'. No rebase needed.",
        }

    target_ref = check["target_ref"]
    proc = run_git(["rebase", target_ref], cwd)
    if proc.returncode != 0:
        return fail(
            "rebase_conflict",
            f"Rebase onto '{target_ref}' stopped due to conflicts. Resolve conflicts manually, then run 'git rebase --continue', or cancel with 'git rebase --abort'.",
            branch=check["branch"],
            target_ref=target_ref,
            target_oid=check["target_oid"],
            expected_remote_oid=check["expected_remote_oid"],
            resume_command="git rebase --continue",
            abort_command="git rebase --abort",
            stderr=proc.stderr.strip(),
            stdout=proc.stdout.strip(),
        )

    new_head_oid = git_stdout(["rev-parse", "HEAD"], cwd)

    # Bounded check: did remote target advance while we were rebasing?
    fetch_again = run_git(["fetch", "--prune", remote, base], cwd)
    latest_target_oid = (
        git_stdout(["rev-parse", "--verify", f"refs/remotes/{target_ref}"], cwd)
        if fetch_again.returncode == 0
        else check["target_oid"]
    )
    target_advanced = (
        latest_target_oid is not None and latest_target_oid != check["target_oid"]
    )

    return {
        **check,
        "ok": True,
        "status": "target_advanced" if target_advanced else "rebased",
        "rebased": True,
        "old_head_oid": check["head_oid"],
        "new_head_oid": new_head_oid,
        "latest_target_oid": latest_target_oid,
        "target_advanced": target_advanced,
        "message": (
            f"Rebase succeeded, but '{target_ref}' advanced again to {latest_target_oid[:12]}. "
            "Do not retry automatically; decide whether to perform one explicit re-rebase."
            if target_advanced and latest_target_oid
            else f"Rebased '{check['branch']}' onto '{target_ref}' ({check['target_oid'][:12]}). "
            "Inspect the rewritten diff and rerun affected validation before pushing."
        ),
    }


def build_push_plan(
    remote: str,
    branch: str,
    expected_remote_oid: str | None,
    *,
    history_rewritten: bool,
) -> dict[str, Any]:
    if not history_rewritten or not expected_remote_oid:
        cmd = ["git", "push", "-u", remote, f"HEAD:{branch}"]
        mode = "normal"
    else:
        cmd = [
            "git",
            "push",
            f"--force-with-lease={branch}:{expected_remote_oid}",
            "--force-if-includes",
            remote,
            f"HEAD:{branch}",
        ]
        mode = "lease"
    return {
        "ok": True,
        "push_mode": mode,
        "command": cmd,
        "command_str": " ".join(cmd),
        "expected_remote_oid": expected_remote_oid,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Preflight, rebase, and safe push planner for land-it."
    )
    parser.add_argument(
        "--cwd",
        type=Path,
        default=Path.cwd(),
        help="Repository working directory (default: current directory).",
    )
    subparsers = parser.add_subparsers(dest="subcommand", required=True)

    for name in ("preflight", "rebase"):
        sub = subparsers.add_parser(name)
        sub.add_argument(
            "--remote", required=True, help="Target remote name (e.g. origin)."
        )
        sub.add_argument(
            "--base", required=True, help="Target base branch name (e.g. main)."
        )
        sub.add_argument(
            "--allow-protected",
            action="store_true",
            help="Allow rebasing a branch whose name is in the default protected set.",
        )
        if name == "preflight":
            sub.add_argument(
                "--no-fetch",
                action="store_true",
                help="Skip git fetch (for offline inspection).",
            )

    push_sub = subparsers.add_parser("push-plan")
    push_sub.add_argument("--remote", required=True, help="Target remote name.")
    push_sub.add_argument("--branch", required=True, help="Remote branch name.")
    push_sub.add_argument(
        "--expected-remote-oid",
        default="",
        help="Expected remote commit OID captured during preflight.",
    )
    push_sub.add_argument(
        "--history-rewritten",
        action="store_true",
        help="Set when rebase rewrote already-pushed commits.",
    )

    args = parser.parse_args(argv)

    if args.subcommand == "preflight":
        result = preflight(
            args.cwd,
            args.remote,
            args.base,
            allow_protected=args.allow_protected,
            fetch=not args.no_fetch,
        )
    elif args.subcommand == "rebase":
        result = do_rebase(
            args.cwd,
            args.remote,
            args.base,
            allow_protected=args.allow_protected,
        )
    else:
        result = build_push_plan(
            args.remote,
            args.branch,
            args.expected_remote_oid or None,
            history_rewritten=args.history_rewritten,
        )

    print(json.dumps(result, indent=2, sort_keys=True))
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
