# Rebase & Safe-Push Reference

Detailed handling for edge cases encountered in Step 1 and Step 4 of `land-it`.

## Preflight Status Codes

`python3 scripts/land_rebase.py preflight --remote <remote> --base <base>`
returns structured JSON with `ok` (`true`/`false`) and `status`:

| Status | Meaning | Action |
| ------ | ------- | ------ |
| `up_to_date` | `HEAD` already contains `<remote>/<base>` | Skip rebase; use normal push if ahead of upstream |
| `rebase_needed` | `<remote>/<base>` has commits not in `HEAD` | Run `rebase` subcommand |
| `dirty_worktree` | Staged, unstaged, or untracked files exist | Stop; ask user or commit cleanly. Never auto-stash or discard edits |
| `ongoing_operation` | Unfinished rebase, merge, cherry-pick, revert, or bisect | Stop; resolve or abort the existing operation first |
| `detached_head` | `HEAD` is detached | Stop; check out a named task branch |
| `protected_branch` | Current branch is `<base>` or a shared/default branch | Stop; switch to a task branch |
| `missing_remote` | `<remote>` is not configured | Stop; verify remote name with `git remote -v` |
| `missing_target_base` | `<base>` could not be fetched from `<remote>` | Stop; verify base branch name from PR metadata or user |
| `upstream_diverged` | Remote task branch has commits missing locally | Stop; inspect `git log HEAD..<upstream>` to avoid overwriting collaborator work |
| `jj_repository` | `.jj` directory detected | Use the Jujutsu workflow below instead of Git rebase |

## Conflict Recovery

When `rebase` returns `status: "rebase_conflict"`, Git is left in the paused
rebase state so no work is lost:

1. Inspect `git status`, the replayed commit, and the upstream changes. Read
   linked issue tracker entries (for example, `bd show <id>`), including
   comments and acceptance criteria for both sides.
2. Resolve each conflict carefully—never blindly run `git checkout --ours` or
   `--theirs` to discard changes.
3. Stage resolved files (`git add <file>`).
4. Run `git rebase --continue`; repeat for subsequent conflicts. Check
   automatically merged callers and tests for silently dropped behavior.
5. If the evidence leaves incompatible requirements, leave the rebase intact
   and ask which behavior should prevail. Do not abort or skip a commit just to
   finish.
6. After completing the rebase, inspect the rewritten diff and proceed with
   documentation curation, committing, and validation before pushing.

## Target Branch Advancing Again

After a successful rebase, `land_rebase.py rebase` fetches `<remote>/<base>`
once more to check if the target moved while rebasing:

- If `status == "target_advanced"`, do **not** enter an unbounded retry loop.
- Report the new target OID to the user or perform at most one explicit
  re-rebase when the branch is still clean and authorized.

## Safe Push & Lease Rejection

- Capture `expected_remote_oid` from `preflight` (before rebasing).

- When history was rewritten on an already-pushed branch, generate the
  explicit-OID lease push command (`--force-with-lease=<branch>:<expected_oid>`
  and `--force-if-includes`) via:

  ```bash
  python3 scripts/land_rebase.py push-plan \
    --remote <remote> \
    --branch <branch> \
    --expected-remote-oid <expected_remote_oid> \
    --history-rewritten
  ```

- If the remote rejects the push (`stale info`), the remote branch moved since
  preflight. Stop, fetch the remote branch, inspect the unexpected commits, and
  coordinate before retrying.

## Jujutsu (`jj`) Workflow

When `preflight` reports `jj_repository`:

1. Fetch latest remote state: `jj git fetch --remote <remote>`
2. Check status for conflicts or unexpected remote divergence: `jj status` and
   `jj log -r '::@ | <base>@<remote>'`
3. Rebase the task stack onto the latest target:
   `jj rebase -s 'roots(<base>@<remote>..@)' -d '<base>@<remote>'`
4. If conflicts appear, resolve them in the working copy and verify `jj status`
   shows no conflicts.
5. Inspect the rewritten diff (`jj diff -r '<base>@<remote>..@'`) and rerun
   affected validation.
6. When authorized to publish, push with `jj git push --bookmark <branch>`.
