---
name: wrap-up
description: Use when wrapping up a finished branch or PR — waits for required remote checks and merge prerequisites on the current head commit before merging, removes the local worktree and branch only after a confirmed merge, and updates any linked remote ticket with what was done and the PR reference.
---

# Wrap Up

## Overview

A structured 4-step workflow to cleanly wrap up a finished task after a pull
request has been opened:

1. **Wait for checks and merge the remote PR** — verify the exact PR head
   commit, wait for all required remote checks and merge prerequisites to
   succeed, merge without bypassing protections, and confirm `MERGED`.
2. **Clean up local git state** — remove the worktree (if in one) and delete
   the local branch, only after the PR is confirmed `MERGED`.
3. **Update the remote ticket system** — if a ticket/issue is linked, ensure it
   references what was done and which PR landed the change.
4. **Report outcome** — summarize PR merge status, cleanup, and ticket updates.

## Step 1: Wait for Required Checks and Merge Remote PR

GitHub (`gh` CLI) is the supported hosting provider. If the repository uses a
different provider without a configured CLI, stop and report the gap.

1. **Run the deterministic check-wait helper** from this skill's directory
   (`scripts/wait-for-pr-checks.py`), which resolves the PR and initial
   `headRefOid`, polls required checks with bounded timeout and exponential
   backoff, invalidates prior results if the head commit changes, and rechecks
   head SHA, required checks, and mergeability immediately before returning:

   ```bash
   python3 scripts/wait-for-pr-checks.py [--timeout 900] [pr-number-or-branch]
   ```

   For check-state classification, empty-check-list rules, unavailable policy
   permissions, and merge-queue behavior, see
   [`references/check-policy.md`](references/check-policy.md).

2. **Handle the helper's JSON output and exit code**:
   - **`status: "already_merged"` (exit 0)**: Skip merging and proceed to Step 2.

   - **`status: "ready_to_merge"` (exit 0)**: Confirm existing user
     authorization to merge, then merge using the repository's allowed strategy
     and pin the verified head commit so new pushes cannot race the merge:

     ```bash
     gh pr merge <pr_number> --match-head-commit <head_sha> --rebase --delete-branch
     ```

     Use `--squash` or `--merge` instead of `--rebase` if required by repo
     settings. For merge-queue branches, omit the strategy flag so `gh pr merge`
     enqueues the PR normally. **Never pass `--admin`** or disable branch
     protections.

   - **`status: "blocked"` (exit 2)** — failed, cancelled, or stale checks;
     head commit changed; draft; conflicts; missing required reviews; behind
     base; policy block; closed PR; or no PR found: **Stop and report the
     exact reason and failing/missing checks.** Leave the worktree and local
     branch intact.

   - **`status: "timeout"` (exit 3)** or **`status: "error"` (exit 4)** —
     pending/missing checks timed out or CLI/API/rate-limit errors persisted:
     **Stop and report the timeout or API error.** Never treat empty check
     output or API errors as success, and leave local state intact.

3. **Confirm merge completion before Step 2**:
   - Re-query `gh pr view <pr_number> --json state,mergedAt,url`.
   - Proceed to Step 2 **only** when `state` is `MERGED`.
   - If `gh pr merge` fails, or if the PR was enqueued in a merge queue and is
     still `OPEN`, stop and report the current state without removing the
     worktree or local branch.

## Step 2: Remove Worktree and Delete Local Branch

Run this step only after the remote PR is confirmed `MERGED`.

1. Verify there are no uncommitted changes (`git status --porcelain`) that would
   be lost. If dirty, stop and ask before removing anything.
2. Determine whether the current directory is a linked git worktree
   (`git rev-parse --git-common-dir` vs `git rev-parse --git-dir`).
3. **If in a linked worktree**:
   - Switch to the main repository root before removing the worktree
     (`git worktree remove <worktree-path>`).
   - If the active session cannot leave the worktree directory, report the
     exact cleanup command for the user to run once they exit the worktree.
4. **Delete the local branch**:
   - Use `git branch -d <branch>` (or `git branch -D <branch>` when the PR was
     rebased or squashed and the remote PR is already confirmed `MERGED`).
   - Optionally run `git fetch --prune` to clean up stale remote-tracking refs.

## Step 3: Update Remote Ticket System (If Relevant)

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
  and merge method; or the exact blocker/timeout/error if stopped.
- **Cleanup**: worktree removal and local/remote branch deletion status.
- **Ticket**: updated ticket link/ID, or why no ticket update was needed.
