---
name: wrap-up
description: Use when wrapping up a finished branch or PR — waits for required remote checks and merge prerequisites on the current head commit before merging, removes the local worktree and branch only after a confirmed merge, closes completed beads after the merge and before removing the worktree, and updates any linked remote ticket with what was done and the PR reference.
---

# Wrap Up

## Overview

A structured 4-step workflow to cleanly wrap up a finished task after a pull
request has been opened:

> **Queued repositories (`merge_queue.enabled == true` in `projects.json`):**
> Do **not** use `wrap-up` to wait for checks, merge PRs, or close beads on a
> Yardmaster-queued repository. For queued repos, `ship-it` submits via
> `yardmaster add` and stops; Yardmaster removes the bead's Rex/Herdr session
> and worktree at submit, runs full checks, fast-forwards the base branch, and
> closes the bead with the PR link after landing. If invoked on a PR in a
> queued repo, check `yardmaster status --repo <slug>` and report its queue
> status instead of merging or deleting local state manually.

1. **Wait for checks and merge the remote PR** — verify the exact PR head
   commit, wait for all required remote checks and merge prerequisites to
   succeed, merge without bypassing protections, and confirm `MERGED`.
2. **Close beads and clean up local git state** — only after the PR is
   confirmed `MERGED`: close the completed beads, then remove the worktree (if
   in one) and delete the local branch.
3. **Update the remote ticket system** — if a ticket/issue is linked, ensure it
   references what was done and which PR landed the change.
4. **Report outcome** — summarize PR merge status, cleanup, and ticket updates.

## Step 1: Wait for Required Checks and Merge Remote PR

GitHub (`gh` CLI) is the supported hosting provider. If the repository uses a
different provider without a configured CLI, stop and report the gap.

1. **Run the deterministic check-wait helper** from this skill's directory
   (`scripts/wait-for-pr-checks.py`), which resolves the PR and initial
   `headRefOid`, polls required checks once a minute, restarts the evaluation
   and the full timeout if the head commit changes, and rechecks head SHA,
   required checks, and mergeability immediately before returning:

   ```bash
   scripts/wait-for-pr-checks.py [--timeout <duration>] [pr-number-or-branch]
   ```

   The wait defaults to 45 minutes. Pass `--timeout` only when the user or task
   asks for another limit: `90m`, `1h30m`, `45s`, or a bare number of seconds.

   The wait outlasts most foreground tool limits, so run the helper in the
   background (or a persistent terminal) and stay on the task until it exits.
   It writes a progress line to stderr every five minutes; relay each one to the
   user. A shorter limit of your own is not a timeout: keep waiting, and do not
   end the task while the helper runs.

   For check-state classification, empty-check-list rules, unavailable policy
   permissions, and merge-queue behavior, see
   [`references/check-policy.md`](references/check-policy.md).

2. **Handle the helper's JSON output and exit code**:
   - **`status: "already_merged"` (exit 0)**: Skip merging and proceed to Step 2.

   - **`status: "ready_to_merge"` (exit 0)**: Continue through merge, cleanup,
     and bead close without waiting for a prompt. If `head_sha` is not the
     commit you pushed, say so in the report. Confirm existing user
     authorization to merge, then merge using the repository's allowed strategy
     and pin the verified head commit so new pushes cannot race the merge:

     ```bash
     gh pr merge <pr_number> --match-head-commit <head_sha> --rebase
     ```

     Omit `--delete-branch` so local branch/worktree deletion is always gated
     by Step 2's cleanliness and branch identity checks (rely on GitHub's
     "Automatically delete head branches" setting or delete the remote branch
     separately after merge confirmation). Use `--squash` or `--merge` instead
     of `--rebase` if required by repo settings. For merge-queue branches, omit
     the strategy flag so `gh pr merge` enqueues the PR normally. **Never pass
     `--admin`** or disable branch protections.

   - **`status: "blocked"`, `reason: "no_pr"` (exit 2)**: There is nothing to
     wait for or merge. Skip the rest of Step 1 without polling and continue to
     Step 2, which verifies the branch is safe to remove without a PR.

   - **Any other `status: "blocked"` (exit 2)** — failed, cancelled, or stale
     checks; draft; conflicts; missing required reviews; behind base; policy
     block; or closed PR: **Stop and report the exact reason and
     failing/missing checks.** Leave the worktree and local branch intact.

   - **`status: "timeout"` (exit 3)**: **Stop.** Leave the PR, worktree, and
     local branch intact and do not close any bead. Report `resume_command`
     verbatim (it names the PR, the worktree, and any `--timeout` override), and
     say that running `wrap-up` on that PR from `worktree_path` finishes the job.

   - **`status: "error"` (exit 4)** — CLI/API/rate-limit errors persisted:
     **Stop and report the API error** (and `resume_command` if present). Never
     treat empty check output or API errors as success, and leave local state
     intact.

3. **Confirm merge completion before Step 2** (skip when there is no PR):
   - Re-query `gh pr view <pr_number> --json state,mergedAt,url`.
   - Proceed to Step 2 **only** when `state` is `MERGED`.
   - If `gh pr merge` fails, or if the PR was enqueued in a merge queue and is
     still `OPEN`, stop and report the current state without removing the
     worktree or local branch.

## Step 2: Close Beads, Remove Worktree, Delete Local Branch

Run this step only after the remote PR is confirmed `MERGED`, or when Step 1
reported `no_pr`. An open PR never reaches this step.

1. **Identify the beads this PR completes** from the task prompt, branch name,
   commits and PR body. Pass each as `--close-bead <id>` to the helper below.
   Leave out beads the PR only partly delivers and report them as left open.
   With no PR (e.g. research), close a bead only after the user confirms the
   work is done: first make sure its findings are in the bead's notes (`bd
   update <id> --append-notes "..."`), then also pass `--close-reason "<what
   was concluded>"`. Without that confirmation, omit `--close-bead` and report
   the bead as left open. Do not run `bd close` yourself: the helper closes
   each bead (reason: the PR URL, or `--close-reason` with no PR), from inside
   the worktree (which holds the Beads configuration), verifies it with `bd
   show`, and only then removes anything.

2. **Run the deterministic cleanup helper** (`scripts/cleanup_worktree.py` from
   this skill's directory) while staying in the target repository checkout,
   passing the exact PR URL or number verified in Step 1 (omit it when there is
   no PR; the helper then uses the current branch, or `--branch`). With no PR
   the helper treats the branch as cleanable only when its tip is already
   contained in the base branch (e.g. no commits or modifications to land); the
   same cleanliness checks apply and no merge wait happens. Otherwise it
   re-verifies
   `gh pr view` reports `state == "MERGED"` and matches `headRefOid`, checks
   `git status --porcelain --untracked-files=all` (Git-ignored files such as
   build output never block and are removed with the worktree), removes
   the verified linked worktree from the main checkout even when invoked
   inside the linked worktree, and deletes the local branch (`-d`, or
   `git update-ref -d` pinned to `headRefOid` for squashed/rebased PRs):

   ```bash
   <skill-dir>/scripts/cleanup_worktree.py \
     [--dry-run] --prune [--close-bead <id>]... [--close-reason <text>] [<pr-url-or-number>]
   ```

3. **Handle the helper's JSON output and exit code**:
   - **`status: "cleaned"` or `"already_clean"` (exit 0)**: Worktree (if any)
     and local branch are cleaned up. Use `main_repo_path` as the working
     directory for subsequent commands; the original directory may be gone.
   - **`status: "dry_run"` (exit 0)**: Verification passed with no mutations;
     review `planned_commands` and re-run without `--dry-run` to execute.
   - **`status: "blocked"` (exit 2)** — PR is not `MERGED` (`OPEN` or
     `CLOSED`), no PR exists and the branch has commits missing from the base
     branch (`unmerged_commits`), local tip does not match `headRefOid`, worktree/branch
     mismatch, locked worktree, or tracked changes or non-ignored
     untracked files (`dirty_worktree`), or a bead that could not be closed
     (`bead_close_failed`): **Stop and report the exact reason.** Leave the
     worktree and local branch intact; never remove them by hand to get past a
     failed close.
   - **`status: "error"` (exit 4)** — `gh`, `git`, or OS error: **Stop and
     report the error** without forcing destructive cleanup.

## Step 3: Update Remote Ticket System (If Relevant)

Beads are already handled by Step 2; this step covers other trackers.

1. Look for a ticket or issue reference in:
   - The branch name (e.g., `eng-123-...`, `issue-42-...`)
   - Commit messages and PR title/body (e.g., `Closes #123`, `ENG-123`, `PROJ-456`)
   - Conversation context
2. If a remote ticket is referenced and a tool (CLI or MCP) is available for
   that tracker (GitHub Issues, Linear, Jira, etc.):
   - Check whether the ticket already references the merged PR and summarizes
     what was done.
   - If missing or incomplete, post a concise comment stating **what was done**
     and linking the **merged PR URL**, and update the ticket status if
     appropriate.
3. If no ticket is referenced (or no integration is available for the tracker),
   note that in the final summary and finish cleanly.

## Step 4: Report Outcome

Provide a concise summary covering:

- **PR**: merged (or already merged) with URL, verified head SHA, check summary,
  and merge method; "no PR" when none existed; or the exact
  blocker/timeout/error if stopped.
- **Cleanup**: worktree removal and local/remote branch deletion status.
- **Ticket**: closed beads (`closed_beads`) or updated ticket link/ID, or why
  nothing was closed or updated.
