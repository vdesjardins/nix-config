---
name: ship-it
description: Use when taking a finished task or feature branch all the way from commit and PR creation through merge, cleanup, and ticket update — orchestrates land-it followed by wrap-up.
---

# Ship It

## Overview

Invoking `ship-it` authorizes the complete end-to-end delivery workflow for the
current task branch without an extra approval prompt between phases:

- **Queued repositories** (`merge_queue.enabled == true` in `projects.json`):
  1. **Phase 1 — Land (`land-it`)**: run **quick checks only**, record the
     required handoff in bead notes (if working on a bead), push safely, and
     create or update the pull request.
  2. **Phase 2 — Submit (`yardmaster add`)**: submit the PR to Yardmaster and
     **stop**. Submitting is approval to land and ends the agent's work — do
     not run `wrap-up` or wait for full checks. Yardmaster removes the bead's
     Rex/Herdr session and worktree (only if clean and pushed), runs full
     checks, fast-forwards the base branch, and closes the bead with the PR
     link.
- **Non-queued repositories** (`merge_queue` absent or `enabled == false`):
  1. **Phase 1 — Land (`land-it`)**: curate `AGENTS.md`/docs, split work into
     focused conventional commits, rebase onto the freshly fetched target
     branch, re-validate, push safely, and create or update the pull request.
  2. **Phase 2 — Wrap Up (`wrap-up`)**: wait for required remote checks and
     merge prerequisites on the exact pushed head commit, merge the PR without
     bypassing protections, confirm `MERGED`, clean up the local worktree and
     branch, and update any linked ticket.

Check `~/projects/chief-of-staff/projects.json` (or `$YARDMASTER_CONFIG`) for
the current repository's `merge_queue.enabled` setting before starting Phase 1.

Honor explicit user limits (for example, “stop before merging” or “local only”
— in those cases, stop at the requested boundary or use `land-it` directly).

## Phase 1: Land the Branch (`land-it`)

Load and follow the `land-it` skill in full:

1. Curate `AGENTS.md` and directly relevant documentation.
2. Commit disjoint changes in focused conventional commits.
3. **Validation & rebase**:
   - **Non-queued repos**: run the full rebase onto the freshly fetched target
     branch (`<remote>/<base>`) and rerun required affected validation
     afterward.
   - **Queued repos** (`merge_queue.enabled == true`): run **quick checks
     only** (Yardmaster performs the rebase and full check suite) and record
     the required handoff in bead notes (`Intent`, `Choices`,
     `Owner instructions`, `How to verify`, plus `Agent` and `Conversation ID`
     best effort) before pushing.
4. Push safely (using explicit `--force-with-lease` when history was rewritten)
   and create or update the pull request.

### Phase 1 Gate

Before starting Phase 2, record:

- **PR number and URL**
- **Target base branch** (`<remote>/<base>`)
- **Verified pushed `HEAD` SHA**

A paused rebase stays in Phase 1: follow `land-it` conflict recovery and resume
shipping when the resolution preserves both sides' intent.

**Stop if Phase 1 cannot complete safely** (unrelated dirty worktree changes,
unresolved intent after conflict recovery, unexpected remote divergence,
failing post-rebase
validation, rejected push lease, or PR creation failure). Report the exact
blocker and do **not** run `wrap-up`.

## Phase 2 (Queued Repos): Submit to Yardmaster

When the current repository has `merge_queue.enabled == true` in
`projects.json`, **skip `wrap-up`** and submit the PR to Yardmaster instead:

1. **Verify handoff in bead notes** (recorded in Phase 1; required for any
   dispatched bead — `yardmaster add` refuses dispatched beads without it):
   `Intent`, `Choices`, `Owner instructions`, `How to verify`, plus `Agent` and
   `Conversation ID` (best effort). Never include tokens or credentials in bead
   notes, commits, or PRs.

2. **Submit to the merge queue**:

   ```bash
   yardmaster add --repo "$repo_slug" --pr "$pr_number" --agent pi
   ```

   Set `repo_slug` and `pr_number` for the PR, use your agent kind in place of
   `pi` if different, and append `--bead "$bead_id"` when working on a bead.

3. **Stop after submission succeeds**: report the PR URL, pushed head SHA, and
   queue entry confirmation. Do **not** wait for remote checks, merge the PR,
   close the bead, or delete the worktree manually — Yardmaster handles cleanup,
   testing, fast-forward landing, and closing the bead.

## Phase 2 (Non-Queued Repos): Wrap Up the PR (`wrap-up`)

Once Phase 1 succeeds with a pushed branch and an open (or already merged) PR,
load and follow the `wrap-up` skill in full, targeting the PR from Phase 1:

1. Run `wrap-up`'s check-wait helper against the PR so required remote checks
   and merge prerequisites are verified on the exact pushed head commit. The
   wait length is `wrap-up`'s; forward `--timeout` only if the user gave one.
2. Merge using the repository's allowed strategy with `--match-head-commit`
   (never `--admin`) and confirm `state` is `MERGED`.
3. Only after `MERGED` is confirmed, close completed beads (through `wrap-up`'s
   cleanup helper, before it removes anything), then remove the linked git
   worktree (if in one) and delete the local branch.
4. Update any other linked ticket or issue tracker with what was done and the
   merged PR URL.

### Phase 2 Gate

**Stop immediately if `wrap-up` reports a blocker, timeout, error, or a PR that
remains `OPEN` in a merge queue.** Leave the local worktree and branch intact
and report the exact status.

## Final Summary

Provide one concise summary covering the full run:

- **Land**: commits/rebase summary and PR URL (created or updated).
- **Merge**: verified head SHA, check summary, merge method, and `MERGED`
  confirmation (or exact blocker/timeout/error if stopped).
- **Cleanup**: worktree removal and local/remote branch deletion status (or the
  exact cleanup command if the active session cannot leave the worktree).
- **Ticket**: updated ticket/issue ID or URL, or why no ticket update was
  needed.

## Quick Reference

| Phase | Delegated Skill | Gate to Continue |
| ----- | --------------- | ---------------- |
| 1. Land | `land-it` | Quick checks (queued) or post-rebase checks (non-queued) green; branch pushed safely; PR open/updated |
| 2a. Submit (queued) | `yardmaster add` | Handoff in bead notes; PR enqueued; stop immediately (no `wrap-up`) |
| 2b. Wrap Up (non-queued) | `wrap-up` | Required checks green on pushed head SHA, PR confirmed `MERGED` |
| 3. Cleanup & Ticket (non-queued) | `wrap-up` | Worktree/branch cleaned up only after `MERGED`; linked ticket updated |

## Guardrails

- **No silent fallthrough:** Never start `wrap-up` if `land-it` failed or
  stopped on conflicts, divergence, or failing validation.
- **No protection bypass:** Never pass `--admin` or force-merge around required
  checks or reviews.
- **No premature cleanup:** Never remove the worktree or delete the local
  branch until `gh pr view` confirms `state == MERGED`.
