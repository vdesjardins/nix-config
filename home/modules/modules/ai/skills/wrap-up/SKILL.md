---
name: wrap-up
description: Use when wrapping up a finished branch or PR — merges the remote PR if not yet merged and mergeable, removes the local worktree and branch after a successful merge, and updates any linked remote ticket with a summary of what was done and the PR reference.
---

# Wrap Up

## Overview

A structured 3-step workflow to cleanly wrap up a finished task after a pull
request has been opened:

1. **Merge the remote PR** — if not already merged and able to merge cleanly.
2. **Clean up local git state** — remove the worktree (if in one) and delete
   the local branch, only after the PR is confirmed merged.
3. **Update the remote ticket system** — if a ticket/issue is linked, ensure it
   references what was done and which PR landed the change.

## Step 1: Check and Merge Remote PR

1. Identify the current branch and its associated PR (e.g., `gh pr view --json number,state,mergeStateStatus,url,headRefName,title,body`).
2. Handle each state:
   - **Already `MERGED`**: Skip merging and proceed to Step 2.
   - **`OPEN` and mergeable**: Merge the PR and delete the remote branch using
     the repository's allowed merge strategy (e.g., `gh pr merge --rebase --delete-branch`,
     or `--squash` / `--merge` if required by repo settings).
   - **`OPEN` but blocked** (failing checks, merge conflicts, missing required
     reviews, or draft): **Stop and report the blocker.** Do not remove the
     worktree or delete the local branch.
   - **No PR found**: Stop and report that no remote PR exists for this branch.
3. Confirm the PR state is `MERGED` before proceeding to Step 2.

## Step 2: Remove Worktree and Delete Local Branch

Only run this step after the remote PR is confirmed `MERGED`.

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

- **PR**: merged (or already merged) with URL and merge method.
- **Cleanup**: worktree removal and local/remote branch deletion status.
- **Ticket**: updated ticket link/ID, or why no ticket update was needed.
