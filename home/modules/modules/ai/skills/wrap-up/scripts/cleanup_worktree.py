#!/usr/bin/env python3
"""Safe post-merge worktree and local branch cleanup helper for the wrap-up skill.

Deterministic stdlib-only helper for Step 2 of wrap-up:
  1. Re-verifies `gh pr view` reports `state == "MERGED"` and captures `headRefOid`.
  2. Enumerates worktrees via `git worktree list --porcelain -z` from the verified
     checkout (never guessing the main repo from `git-common-dir.parent`).
  3. Verifies target branch tip and worktree HEAD match `headRefOid` before any
     mutation so newer local commits or unrelated worktrees are never deleted.
  4. Short-circuits idempotently (`already_clean`, exit 0) when neither the
     target worktree nor the local branch remains.
  5. Checks `git status --porcelain --untracked-files=all --ignored=matching` on
     the checkout being modified, blocking on uncommitted changes or ignored
     local files (unless `--allow-ignored` is passed).
  6. Protects both the physical process CWD and `--cwd` against removing an
     active worktree, emitting a safe re-invocation command when inside it.
  7. Safely removes the linked worktree and deletes the local branch (`git branch -d`,
     falling back to CAS `git update-ref -d refs/heads/<branch> <headRefOid>`
     only after `MERGED` and `headRefOid` match are confirmed).

Exit codes:
  0: Cleanup completed (`cleaned`), already clean (`already_clean`), or
     dry-run succeeded (`dry_run`).
  2: Blocked by non-transient state (PR not MERGED, OID/branch mismatch, dirty
     worktree, ignored files in worktree, locked worktree, bare repo, CWD inside
     linked worktree requiring manual cleanup, or branch checked out elsewhere).
  4: CLI/API/git/OS error (e.g. missing `gh`/`git`, API failure, invalid JSON,
     not a git repo).
"""

from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Protocol


PR_VIEW_FIELDS = "number,url,state,mergedAt,headRefName,headRefOid,baseRefName"


@dataclass
class CommandResult:
    returncode: int
    stdout: str
    stderr: str


class CommandRunner(Protocol):
    def __call__(
        self, args: list[str], cwd: str | Path | None = None
    ) -> CommandResult: ...


def default_runner(
    args: list[str], cwd: str | Path | None = None
) -> CommandResult:
    try:
        proc = subprocess.run(
            args,
            cwd=str(cwd) if cwd is not None else None,
            shell=False,
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError as exc:
        return CommandResult(127, "", str(exc))
    return CommandResult(proc.returncode, proc.stdout, proc.stderr)


@dataclass
class WorktreeEntry:
    path: Path
    head_oid: str | None = None
    branch: str | None = None
    is_bare: bool = False
    is_detached: bool = False
    is_locked: bool = False


@dataclass
class RepoInfo:
    toplevel: Path
    git_dir: Path
    git_common_dir: Path
    is_linked_worktree: bool
    current_branch: str | None


@dataclass
class CleanupOutcome:
    status: str  # "cleaned" | "already_clean" | "dry_run" | "blocked" | "manual_cleanup_required" | "error"
    reason: str
    message: str
    exit_code: int
    pr_number: int | None = None
    pr_url: str | None = None
    pr_state: str | None = None
    head_oid: str | None = None
    branch: str | None = None
    base_branch: str | None = None
    is_linked_worktree: bool = False
    worktree_path: str | None = None
    main_repo_path: str | None = None
    cwd_in_worktree: bool = False
    worktree_removed: bool = False
    branch_deleted: bool = False
    branch_delete_force: bool = False
    pruned: bool = False
    dry_run: bool = False
    planned_commands: list[str] = field(default_factory=list)
    manual_commands: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "status": self.status,
            "reason": self.reason,
            "message": self.message,
            "pr_number": self.pr_number,
            "pr_url": self.pr_url,
            "pr_state": self.pr_state,
            "head_oid": self.head_oid,
            "branch": self.branch,
            "base_branch": self.base_branch,
            "is_linked_worktree": self.is_linked_worktree,
            "worktree_path": self.worktree_path,
            "main_repo_path": self.main_repo_path,
            "cwd_in_worktree": self.cwd_in_worktree,
            "worktree_removed": self.worktree_removed,
            "branch_deleted": self.branch_deleted,
            "branch_delete_force": self.branch_delete_force,
            "pruned": self.pruned,
            "dry_run": self.dry_run,
        }
        if self.planned_commands:
            payload["planned_commands"] = self.planned_commands
        if self.manual_commands:
            payload["manual_commands"] = self.manual_commands
            payload["manual_command"] = " && ".join(self.manual_commands)
        return payload


def _resolve_path(path: Path) -> Path:
    try:
        return path.resolve()
    except OSError:
        return Path(os.path.abspath(str(path)))


def _is_subpath(child: Path, parent: Path) -> bool:
    child_r = _resolve_path(child)
    parent_r = _resolve_path(parent)
    return child_r == parent_r or parent_r in child_r.parents


def _shell_cmd(parts: list[str]) -> str:
    return " ".join(shlex.quote(part) for part in parts)


def fetch_pr(
    runner: CommandRunner,
    pr_ref: str | None = None,
    repo: str | None = None,
    cwd: Path | None = None,
) -> tuple[dict[str, Any] | None, str | None, bool]:
    """Return (pr_json, error_message, is_not_found)."""
    cmd = ["gh", "pr", "view"]
    if pr_ref:
        cmd.append(pr_ref)
    cmd.extend(["--json", PR_VIEW_FIELDS])
    if repo:
        cmd.extend(["-R", repo])
    res = runner(cmd, cwd=cwd)
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        lower = err.lower()
        not_found = (
            "no pull requests found" in lower
            or "could not resolve to a pullrequest" in lower
        )
        return None, err or "gh pr view failed", not_found
    try:
        data = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        return None, f"Invalid JSON from gh pr view: {exc}", False
    if not isinstance(data, dict):
        return None, "Unexpected non-object JSON from gh pr view", False
    return data, None, False


def inspect_repo(
    runner: CommandRunner, cwd: Path
) -> tuple[RepoInfo | None, str | None]:
    """Inspect git repository preserving meaningful path whitespace."""
    res = runner(
        [
            "git",
            "rev-parse",
            "--show-toplevel",
            "--git-dir",
            "--git-common-dir",
        ],
        cwd=cwd,
    )
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        return None, err or "Not inside a git repository"

    lines = res.stdout.rstrip("\n").split("\n")
    if len(lines) < 3 or any(not line for line in lines[:3]):
        return None, f"Unexpected git rev-parse output: {res.stdout!r}"

    toplevel = _resolve_path(Path(lines[0]))
    git_dir_raw = Path(lines[1])
    git_common_raw = Path(lines[2])
    git_dir = _resolve_path(
        git_dir_raw if git_dir_raw.is_absolute() else cwd / git_dir_raw
    )
    git_common_dir = _resolve_path(
        git_common_raw if git_common_raw.is_absolute() else cwd / git_common_raw
    )

    is_linked = git_dir != git_common_dir

    branch_res = runner(["git", "symbolic-ref", "--quiet", "--short", "HEAD"], cwd=cwd)
    current_branch = (
        branch_res.stdout.rstrip("\n")
        if branch_res.returncode == 0 and branch_res.stdout.rstrip("\n")
        else None
    )

    return (
        RepoInfo(
            toplevel=toplevel,
            git_dir=git_dir,
            git_common_dir=git_common_dir,
            is_linked_worktree=is_linked,
            current_branch=current_branch,
        ),
        None,
    )


def list_worktrees(
    runner: CommandRunner, repo_dir: Path
) -> tuple[list[WorktreeEntry] | None, str | None]:
    """Parse `git worktree list --porcelain -z` preserving exact path bytes."""
    res = runner(["git", "worktree", "list", "--porcelain", "-z"], cwd=repo_dir)
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        return None, err or "git worktree list failed"

    entries: list[WorktreeEntry] = []
    current: WorktreeEntry | None = None

    for token in res.stdout.split("\0"):
        if token == "":
            if current is not None:
                entries.append(current)
                current = None
            continue
        if token.startswith("worktree "):
            if current is not None:
                entries.append(current)
            raw_path = token[len("worktree ") :]
            if not raw_path:
                return None, "Malformed worktree record: empty path"
            current = WorktreeEntry(path=_resolve_path(Path(raw_path)))
        elif current is None:
            return None, f"Malformed worktree record before worktree header: {token!r}"
        elif token.startswith("HEAD "):
            current.head_oid = token[len("HEAD ") :]
        elif token.startswith("branch "):
            ref = token[len("branch ") :]
            if ref.startswith("refs/heads/"):
                current.branch = ref[len("refs/heads/") :]
            else:
                current.branch = ref
        elif token == "bare":
            current.is_bare = True
        elif token == "detached":
            current.is_detached = True
        elif token == "locked" or token.startswith("locked "):
            current.is_locked = True

    if current is not None:
        entries.append(current)
    return entries, None


def check_worktree_status(
    runner: CommandRunner, target_dir: Path, *, check_ignored: bool
) -> tuple[str, str | None]:
    """Return (state, detail) where state is 'clean' | 'dirty' | 'ignored' | 'error'."""
    cmd = ["git", "status", "--porcelain", "--untracked-files=all"]
    if check_ignored:
        cmd.append("--ignored=matching")
    res = runner(cmd, cwd=target_dir)
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        return "error", err or "git status --porcelain failed"

    dirty_lines: list[str] = []
    ignored_lines: list[str] = []
    for line in res.stdout.splitlines():
        if not line:
            continue
        if line.startswith("!! "):
            ignored_lines.append(line)
        else:
            dirty_lines.append(line)

    if dirty_lines:
        return "dirty", "\n".join(dirty_lines)
    if check_ignored and ignored_lines:
        return "ignored", "\n".join(ignored_lines)
    return "clean", None


def resolve_local_branch_oid(
    runner: CommandRunner, repo_dir: Path, branch: str
) -> tuple[str | None, bool, str | None]:
    """Return (oid, exists, error)."""
    res = runner(
        ["git", "rev-parse", "--verify", "--quiet", f"refs/heads/{branch}"],
        cwd=repo_dir,
    )
    if res.returncode == 0:
        oid = res.stdout.strip()
        return oid, True, None
    if res.returncode == 1 and not res.stderr.strip():
        return None, False, None
    err = (res.stderr or res.stdout).strip()
    return None, False, err or "git rev-parse failed"


def is_ancestor(
    runner: CommandRunner, repo_dir: Path, ancestor_oid: str, descendant_ref: str
) -> bool:
    res = runner(
        ["git", "merge-base", "--is-ancestor", ancestor_oid, descendant_ref],
        cwd=repo_dir,
    )
    return res.returncode == 0


def build_manual_commands(
    *,
    main_repo: Path,
    pr_identifier: str,
    worktree_path: Path | None = None,
    prune: bool = False,
    allow_ignored: bool = False,
    repo: str | None = None,
) -> list[str]:
    """Emit a safe directory change + re-invocation of this verifying helper."""
    script_path = str(_resolve_path(Path(__file__)))
    reinvoke = ["python3", script_path, pr_identifier]
    if repo:
        reinvoke.extend(["-R", repo])
    if worktree_path is not None:
        reinvoke.extend(["--worktree", str(worktree_path)])
    if prune:
        reinvoke.append("--prune")
    if allow_ignored:
        reinvoke.append("--allow-ignored")
    return [
        _shell_cmd(["cd", str(main_repo)]),
        _shell_cmd(reinvoke),
    ]


def run_cleanup(
    *,
    pr_ref: str | None = None,
    repo: str | None = None,
    branch: str | None = None,
    worktree: str | None = None,
    cwd: Path | None = None,
    process_cwd: Path | None = None,
    dry_run: bool = False,
    prune: bool = False,
    allow_ignored: bool = False,
    runner: CommandRunner = default_runner,
) -> CleanupOutcome:
    actual_process_cwd = _resolve_path(
        process_cwd if process_cwd is not None else Path.cwd()
    )
    effective_cwd = _resolve_path(cwd) if cwd is not None else actual_process_cwd

    # 1. Inspect git repository from effective_cwd
    repo_info, repo_err = inspect_repo(runner, effective_cwd)
    if repo_err or repo_info is None:
        return CleanupOutcome(
            status="error",
            reason="not_a_git_repo",
            message=repo_err or "Not inside a git repository",
            exit_code=4,
            dry_run=dry_run,
        )

    # 2. Enumerate worktrees from the verified checkout to find the main repo
    worktrees, wt_err = list_worktrees(runner, repo_info.toplevel)
    if wt_err or not worktrees:
        return CleanupOutcome(
            status="error",
            reason="git_worktree_list_error",
            message=f"Failed to list git worktrees: {wt_err or 'empty list'}",
            exit_code=4,
            is_linked_worktree=repo_info.is_linked_worktree,
            dry_run=dry_run,
        )

    primary_wt = worktrees[0]
    if primary_wt.is_bare:
        return CleanupOutcome(
            status="blocked",
            reason="bare_repo_unsupported",
            message="Primary worktree is a bare repository; refusing automatic cleanup.",
            exit_code=2,
            is_linked_worktree=repo_info.is_linked_worktree,
            main_repo_path=str(primary_wt.path),
            dry_run=dry_run,
        )
    main_repo = primary_wt.path
    linked_worktrees = worktrees[1:]

    # 3. Re-verify PR state & headRefOid via `gh pr view`
    effective_pr_ref = pr_ref or branch
    pr_data, pr_err, pr_not_found = fetch_pr(
        runner, pr_ref=effective_pr_ref, repo=repo, cwd=effective_cwd
    )
    if pr_err or pr_data is None:
        if pr_not_found:
            return CleanupOutcome(
                status="blocked",
                reason="pr_not_found",
                message=f"No pull request found: {pr_err}",
                exit_code=2,
                is_linked_worktree=repo_info.is_linked_worktree,
                main_repo_path=str(main_repo),
                dry_run=dry_run,
            )
        return CleanupOutcome(
            status="error",
            reason="gh_error",
            message=f"Failed to query PR state: {pr_err}",
            exit_code=4,
            is_linked_worktree=repo_info.is_linked_worktree,
            main_repo_path=str(main_repo),
            dry_run=dry_run,
        )

    pr_number = pr_data.get("number")
    pr_url = pr_data.get("url")
    pr_state = str(pr_data.get("state") or "").upper()
    head_ref = pr_data.get("headRefName")
    head_oid = pr_data.get("headRefOid")
    base_ref = pr_data.get("baseRefName")
    pr_identifier = str(pr_url or pr_ref or pr_number or head_ref or "")

    if pr_state != "MERGED":
        return CleanupOutcome(
            status="blocked",
            reason="pr_not_merged",
            message=(
                f"PR #{pr_number} is {pr_state or 'UNKNOWN'}, not MERGED; "
                "refusing to remove worktree or delete local branch."
            ),
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=str(head_ref) if head_ref else branch,
            base_branch=base_ref,
            is_linked_worktree=repo_info.is_linked_worktree,
            main_repo_path=str(main_repo),
            dry_run=dry_run,
        )

    if not head_ref or not head_oid:
        return CleanupOutcome(
            status="error",
            reason="incomplete_pr_metadata",
            message="gh pr view response is missing headRefName or headRefOid.",
            exit_code=4,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=str(head_ref) if head_ref else branch,
            base_branch=base_ref,
            is_linked_worktree=repo_info.is_linked_worktree,
            main_repo_path=str(main_repo),
            dry_run=dry_run,
        )

    target_branch = str(head_ref)
    if branch and branch != target_branch:
        return CleanupOutcome(
            status="blocked",
            reason="branch_mismatch",
            message=(
                f"Requested branch {branch!r} does not match merged PR #{pr_number} "
                f"head branch {target_branch!r}."
            ),
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=repo_info.is_linked_worktree,
            main_repo_path=str(main_repo),
            dry_run=dry_run,
        )

    # 4. Select & verify target linked worktree (bound to target_branch & head_oid)
    target_wt_entry: WorktreeEntry | None = None
    if worktree:
        wt_raw = Path(worktree)
        candidate = _resolve_path(
            wt_raw if wt_raw.is_absolute() else effective_cwd / wt_raw
        )
        matched = [wt for wt in linked_worktrees if wt.path == candidate]
        if not matched:
            return CleanupOutcome(
                status="blocked",
                reason="worktree_not_found",
                message=f"Explicit worktree {candidate} is not a registered linked worktree.",
                exit_code=2,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                worktree_path=str(candidate),
                main_repo_path=str(main_repo),
                dry_run=dry_run,
            )
        target_wt_entry = matched[0]
        if target_wt_entry.is_detached or target_wt_entry.branch != target_branch:
            return CleanupOutcome(
                status="blocked",
                reason="worktree_branch_mismatch",
                message=(
                    f"Worktree {candidate} is on {target_wt_entry.branch or 'detached HEAD'}, "
                    f"not merged PR branch {target_branch!r}."
                ),
                exit_code=2,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=True,
                worktree_path=str(candidate),
                main_repo_path=str(main_repo),
                dry_run=dry_run,
            )
    else:
        for wt in linked_worktrees:
            if not wt.is_detached and wt.branch == target_branch:
                target_wt_entry = wt
                break

    target_worktree = target_wt_entry.path if target_wt_entry else None
    is_linked = target_worktree is not None

    # Protect BOTH physical process CWD and effective --cwd
    cwd_in_worktree = target_worktree is not None and (
        _is_subpath(effective_cwd, target_worktree)
        or _is_subpath(actual_process_cwd, target_worktree)
    )

    # 5. Check whether the local branch exists and verify its tip OID
    local_oid, branch_exists, ref_err = resolve_local_branch_oid(
        runner, main_repo, target_branch
    )
    if ref_err:
        return CleanupOutcome(
            status="error",
            reason="git_rev_parse_error",
            message=f"Failed to resolve local branch {target_branch!r}: {ref_err}",
            exit_code=4,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=is_linked,
            worktree_path=str(target_worktree) if target_worktree else None,
            main_repo_path=str(main_repo),
            cwd_in_worktree=cwd_in_worktree,
            dry_run=dry_run,
        )

    # 6. Idempotent repeat run: check BEFORE cleanliness of unrelated main_repo
    if target_worktree is None and not branch_exists:
        planned = [_shell_cmd(["git", "fetch", "--prune"])] if prune else []
        pruned = False
        if prune and not dry_run:
            prune_res = runner(["git", "fetch", "--prune"], cwd=main_repo)
            if prune_res.returncode != 0:
                err = (prune_res.stderr or prune_res.stdout).strip()
                return CleanupOutcome(
                    status="error",
                    reason="git_fetch_prune_error",
                    message=f"git fetch --prune failed: {err}",
                    exit_code=4,
                    pr_number=pr_number,
                    pr_url=pr_url,
                    pr_state=pr_state,
                    head_oid=head_oid,
                    branch=target_branch,
                    base_branch=base_ref,
                    is_linked_worktree=False,
                    main_repo_path=str(main_repo),
                    dry_run=dry_run,
                )
            pruned = True
        return CleanupOutcome(
            status="dry_run" if dry_run else "already_clean",
            reason="already_clean",
            message="Worktree and local branch are already cleaned up.",
            exit_code=0,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=False,
            main_repo_path=str(main_repo),
            pruned=pruned,
            dry_run=dry_run,
            planned_commands=planned if dry_run else [],
        )

    # 7. Verify local branch tip and worktree HEAD match PR headRefOid
    if branch_exists and local_oid != head_oid:
        return CleanupOutcome(
            status="blocked",
            reason="head_oid_mismatch",
            message=(
                f"Local branch {target_branch!r} tip ({local_oid}) does not match "
                f"merged PR #{pr_number} headRefOid ({head_oid}); refusing to delete "
                "potentially unmerged commits."
            ),
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=is_linked,
            worktree_path=str(target_worktree) if target_worktree else None,
            main_repo_path=str(main_repo),
            cwd_in_worktree=cwd_in_worktree,
            dry_run=dry_run,
        )

    if target_wt_entry is not None and target_wt_entry.head_oid != head_oid:
        return CleanupOutcome(
            status="blocked",
            reason="head_oid_mismatch",
            message=(
                f"Worktree {target_worktree} HEAD ({target_wt_entry.head_oid}) does not "
                f"match merged PR #{pr_number} headRefOid ({head_oid})."
            ),
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=True,
            worktree_path=str(target_worktree),
            main_repo_path=str(main_repo),
            cwd_in_worktree=cwd_in_worktree,
            dry_run=dry_run,
        )

    if target_wt_entry is not None and target_wt_entry.is_locked:
        return CleanupOutcome(
            status="blocked",
            reason="worktree_locked",
            message=f"Linked worktree {target_worktree} is locked; unlock it before removing.",
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=True,
            worktree_path=str(target_worktree),
            main_repo_path=str(main_repo),
            cwd_in_worktree=cwd_in_worktree,
            dry_run=dry_run,
        )

    # 8. Check cleanliness of the checkout that will be modified
    need_checkout_base = (
        not is_linked
        and branch_exists
        and primary_wt.branch == target_branch
    )
    if target_worktree is not None or need_checkout_base:
        status_dir = target_worktree if target_worktree is not None else main_repo
        status_state, status_detail = check_worktree_status(
            runner,
            status_dir,
            check_ignored=(target_worktree is not None and not allow_ignored),
        )
        if status_state == "error":
            return CleanupOutcome(
                status="error",
                reason="git_status_error",
                message=f"Failed to check git status: {status_detail}",
                exit_code=4,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=is_linked,
                worktree_path=str(target_worktree) if target_worktree else None,
                main_repo_path=str(main_repo),
                cwd_in_worktree=cwd_in_worktree,
                dry_run=dry_run,
            )
        if status_state == "dirty":
            return CleanupOutcome(
                status="blocked",
                reason="dirty_worktree",
                message=(
                    f"Uncommitted changes detected in {status_dir}; "
                    "refusing to remove worktree or delete local branch."
                ),
                exit_code=2,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=is_linked,
                worktree_path=str(target_worktree) if target_worktree else None,
                main_repo_path=str(main_repo),
                cwd_in_worktree=cwd_in_worktree,
                dry_run=dry_run,
            )
        if status_state == "ignored":
            return CleanupOutcome(
                status="blocked",
                reason="ignored_files_present",
                message=(
                    f"Ignored local files detected in {status_dir} (pass --allow-ignored "
                    "to remove them with the worktree)."
                ),
                exit_code=2,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=is_linked,
                worktree_path=str(target_worktree) if target_worktree else None,
                main_repo_path=str(main_repo),
                cwd_in_worktree=cwd_in_worktree,
                dry_run=dry_run,
            )

    # 9. If CWD (physical or --cwd) is inside the linked worktree, emit safe re-invocation
    if cwd_in_worktree and target_worktree is not None:
        manual_cmds = build_manual_commands(
            main_repo=main_repo,
            pr_identifier=pr_identifier,
            worktree_path=target_worktree,
            prune=prune,
            allow_ignored=allow_ignored,
            repo=repo,
        )
        return CleanupOutcome(
            status="manual_cleanup_required",
            reason="cwd_in_worktree",
            message=(
                "Current working directory is inside the linked worktree. "
                "Leave the worktree and run the emitted manual command."
            ),
            exit_code=2,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=True,
            worktree_path=str(target_worktree),
            main_repo_path=str(main_repo),
            cwd_in_worktree=True,
            dry_run=dry_run,
            manual_commands=manual_cmds,
        )

    # 10. If in main repo and currently on target_branch, verify base_ref exists
    checkout_target: str | None = None
    if need_checkout_base:
        if base_ref:
            _, base_exists, base_err = resolve_local_branch_oid(
                runner, main_repo, base_ref
            )
            if base_err:
                return CleanupOutcome(
                    status="error",
                    reason="git_rev_parse_error",
                    message=f"Failed to resolve base branch {base_ref!r}: {base_err}",
                    exit_code=4,
                    pr_number=pr_number,
                    pr_url=pr_url,
                    pr_state=pr_state,
                    head_oid=head_oid,
                    branch=target_branch,
                    base_branch=base_ref,
                    is_linked_worktree=False,
                    main_repo_path=str(main_repo),
                    dry_run=dry_run,
                )
            if base_exists:
                checkout_target = base_ref
        if checkout_target is None:
            return CleanupOutcome(
                status="blocked",
                reason="branch_currently_checked_out",
                message=(
                    f"Branch {target_branch!r} is currently checked out in the main "
                    "repository and no local base branch is available to switch to."
                ),
                exit_code=2,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=False,
                main_repo_path=str(main_repo),
                dry_run=dry_run,
            )

    # 11. Build exact plan (shared by dry-run and execution)
    merge_check_ref = checkout_target or "HEAD"
    will_force_delete = (
        branch_exists
        and local_oid is not None
        and not is_ancestor(runner, main_repo, local_oid, merge_check_ref)
    )

    planned: list[str] = []
    if checkout_target:
        planned.append(_shell_cmd(["git", "checkout", checkout_target]))
    if target_worktree is not None:
        planned.append(_shell_cmd(["git", "worktree", "remove", str(target_worktree)]))
    if branch_exists:
        if will_force_delete:
            planned.append(
                _shell_cmd(
                    ["git", "update-ref", "-d", f"refs/heads/{target_branch}", head_oid]
                )
            )
        else:
            planned.append(_shell_cmd(["git", "branch", "-d", target_branch]))
    if prune:
        planned.append(_shell_cmd(["git", "fetch", "--prune"]))

    if dry_run:
        return CleanupOutcome(
            status="dry_run",
            reason="dry_run",
            message="Dry run: PR is MERGED and workspace is clean; no changes made.",
            exit_code=0,
            pr_number=pr_number,
            pr_url=pr_url,
            pr_state=pr_state,
            head_oid=head_oid,
            branch=target_branch,
            base_branch=base_ref,
            is_linked_worktree=is_linked,
            worktree_path=str(target_worktree) if target_worktree else None,
            main_repo_path=str(main_repo),
            cwd_in_worktree=False,
            branch_delete_force=will_force_delete,
            dry_run=True,
            planned_commands=planned,
        )

    # 12. Execute verified plan
    if checkout_target:
        co_res = runner(["git", "checkout", checkout_target], cwd=main_repo)
        if co_res.returncode != 0:
            err = (co_res.stderr or co_res.stdout).strip()
            return CleanupOutcome(
                status="error",
                reason="git_checkout_error",
                message=f"Failed to checkout {checkout_target!r}: {err}",
                exit_code=4,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=is_linked,
                worktree_path=str(target_worktree) if target_worktree else None,
                main_repo_path=str(main_repo),
            )

    worktree_removed = False
    if target_worktree is not None:
        rm_res = runner(
            ["git", "worktree", "remove", str(target_worktree)],
            cwd=main_repo,
        )
        if rm_res.returncode != 0:
            err = (rm_res.stderr or rm_res.stdout).strip()
            return CleanupOutcome(
                status="error",
                reason="git_worktree_remove_error",
                message=f"Failed to remove worktree {target_worktree}: {err}",
                exit_code=4,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=True,
                worktree_path=str(target_worktree),
                main_repo_path=str(main_repo),
            )
        worktree_removed = True

    branch_deleted = False
    branch_delete_force = False
    if branch_exists:
        if not will_force_delete:
            del_res = runner(["git", "branch", "-d", target_branch], cwd=main_repo)
            if del_res.returncode == 0:
                branch_deleted = True
        if not branch_deleted:
            # CAS delete pinned to verified headRefOid so concurrent commits are never lost.
            cas_res = runner(
                ["git", "update-ref", "-d", f"refs/heads/{target_branch}", head_oid],
                cwd=main_repo,
            )
            if cas_res.returncode != 0:
                err = (cas_res.stderr or cas_res.stdout).strip()
                return CleanupOutcome(
                    status="error",
                    reason="git_branch_delete_error",
                    message=f"Failed to delete local branch {target_branch!r}: {err}",
                    exit_code=4,
                    pr_number=pr_number,
                    pr_url=pr_url,
                    pr_state=pr_state,
                    head_oid=head_oid,
                    branch=target_branch,
                    base_branch=base_ref,
                    is_linked_worktree=is_linked,
                    worktree_path=str(target_worktree) if target_worktree else None,
                    main_repo_path=str(main_repo),
                    worktree_removed=worktree_removed,
                )
            branch_deleted = True
            branch_delete_force = True

    pruned = False
    if prune:
        prune_res = runner(["git", "fetch", "--prune"], cwd=main_repo)
        if prune_res.returncode != 0:
            err = (prune_res.stderr or prune_res.stdout).strip()
            return CleanupOutcome(
                status="error",
                reason="git_fetch_prune_error",
                message=f"git fetch --prune failed: {err}",
                exit_code=4,
                pr_number=pr_number,
                pr_url=pr_url,
                pr_state=pr_state,
                head_oid=head_oid,
                branch=target_branch,
                base_branch=base_ref,
                is_linked_worktree=is_linked,
                worktree_path=str(target_worktree) if target_worktree else None,
                main_repo_path=str(main_repo),
                worktree_removed=worktree_removed,
                branch_deleted=branch_deleted,
                branch_delete_force=branch_delete_force,
            )
        pruned = True

    return CleanupOutcome(
        status="cleaned",
        reason="cleaned",
        message="Post-merge cleanup completed.",
        exit_code=0,
        pr_number=pr_number,
        pr_url=pr_url,
        pr_state=pr_state,
        head_oid=head_oid,
        branch=target_branch,
        base_branch=base_ref,
        is_linked_worktree=is_linked,
        worktree_path=str(target_worktree) if target_worktree else None,
        main_repo_path=str(main_repo),
        worktree_removed=worktree_removed,
        branch_deleted=branch_deleted,
        branch_delete_force=branch_delete_force,
        pruned=pruned,
    )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Safely remove a linked worktree and delete the local branch "
            "after confirming the GitHub PR is MERGED and headRefOid matches."
        )
    )
    parser.add_argument(
        "pr",
        nargs="?",
        default=None,
        help="Optional PR number, URL, or branch name (defaults to current branch PR).",
    )
    parser.add_argument(
        "-R",
        "--repo",
        default=None,
        help="Optional GitHub repository in OWNER/REPO format.",
    )
    parser.add_argument(
        "--branch",
        default=None,
        help="Expected local branch name (must match PR headRefName).",
    )
    parser.add_argument(
        "--worktree",
        default=None,
        help="Explicit linked worktree path to remove (must match PR branch and headRefOid).",
    )
    parser.add_argument(
        "--cwd",
        default=None,
        help="Working directory to inspect (defaults to current directory).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Verify PR state and git cleanliness and print planned commands without mutating.",
    )
    parser.add_argument(
        "--prune",
        action="store_true",
        help="Also run `git fetch --prune` after cleanup.",
    )
    parser.add_argument(
        "--allow-ignored",
        action="store_true",
        help="Allow removing a linked worktree that contains gitignored local files.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    outcome = run_cleanup(
        pr_ref=args.pr,
        repo=args.repo,
        branch=args.branch,
        worktree=args.worktree,
        cwd=Path(args.cwd) if args.cwd else None,
        dry_run=args.dry_run,
        prune=args.prune,
        allow_ignored=args.allow_ignored,
    )
    print(json.dumps(outcome.to_dict(), indent=2))
    return outcome.exit_code


if __name__ == "__main__":
    sys.exit(main())
