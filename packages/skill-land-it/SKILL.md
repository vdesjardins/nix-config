---
name: land-it
description: Use when finishing a task or feature branch and preparing to land changes—fetching and rebasing onto the latest target branch and resolving conflicts first, curating AGENTS.md/docs, splitting work into conventional commits, and opening or updating a pull request.
---

# Land It

## Overview

Invoking `land-it` requests all four steps for the current task branch,
including pushing it and opening or updating its PR without another approval
prompt. Honor explicit limits such as “local only” or “do not push.”

1. **Resolve queue mode and run preflight** — fetch `<remote>/<base>`. For
   non-queued repositories, rebase onto the fetched base, resolve conflicts,
   and inspect the rewritten diff. Queued repositories defer rebasing to
   Yardmaster.
2. **Curate `AGENTS.md` and documentation** — remove noise, add only
   high-impact session learnings against the latest upstream state.
3. **Commit in focused, conventional commits & validate** — follow
   `conventional-commits`, split disjoint concerns, and run affected validation
   against the rebased branch.
4. **Push safely & create/update the pull request** — publish the validated
   task branch and return its PR URL. Stop there; merging and deployment are
   outside this workflow.

## Step 1: Resolve Queue Mode, Fetch, and Rebase if Needed

Before preflight, check the repository's `merge_queue.enabled` in
`~/projects/chief-of-staff/projects.json` (or `$YARDMASTER_CONFIG`). If enabled,
run preflight but skip the local rebase and Step 1.3. Continue to Step 2 after
preflight succeeds. Yardmaster rebases after submission.

For non-queued repositories, a **full rebase** replays every task commit onto
the freshly fetched target branch (`<remote>/<base>`). Do **not**
confuse this with `git pull --rebase` against the task branch's own upstream,
which only replays onto the stale task upstream and leaves the branch behind the
target.

### 1.1 Resolve `<remote>` and `<base>`

Determine the real target branch—never assume `origin/main`:

1. If an open PR exists, read its base branch:
   `gh pr view --json baseRefName,headRefName,headRefOid`
2. Otherwise use the user's stated target or the remote's default branch
   (`git symbolic-ref refs/remotes/<remote>/HEAD`).

### 1.2 Run preflight and rebase only if non-queued

Run preflight via Python (from the skill directory):

```bash
python3 scripts/land_rebase.py preflight --remote <remote> --base <base>
```

Only for non-queued repositories, follow successful preflight with:

```bash
python3 scripts/land_rebase.py rebase --remote <remote> --base <base>
```

Preflight verifies a clean worktree, no ongoing rebase/merge, a named non-shared
branch (and flags Jujutsu repos), fetches `<remote>/<base>` and any task
upstream, and rejects unexpected remote divergence so collaborator work is
never overwritten. Never auto-stash, drop edits, or discard conflicts.

- **`dirty_worktree`:** Commit or resolve uncommitted changes cleanly first
  (following `conventional-commits` if committing task work) before running
  `rebase`. Never auto-stash or discard edits.
- **`up_to_date`:** Branch already contains `<remote>/<base>`; no rebase needed.
- **`rebase_conflict`:** Resolve and continue without waiting for another
  prompt when both sides' intent is clear. Consult linked issues and acceptance
  criteria; ask only if the resolution still requires a product decision.
  Follow conflict recovery in
  [references/rebase-workflow.md](references/rebase-workflow.md).
- **`target_advanced`:** Remote target moved again during rebase; do not enter
  an unbounded retry loop (see
  [references/rebase-workflow.md](references/rebase-workflow.md)).

For Jujutsu repositories, conflict handling, upstream divergence, and other
edge cases, read [references/rebase-workflow.md](references/rebase-workflow.md).

### 1.3 Post-rebase diff inspection

When commits were replayed, inspect the rewritten diff
(`git diff <remote>/<base>...HEAD` and `git range-diff <old_head> <new_head>`
if helpful) before proceeding to documentation curation and final validation.

## Step 2: Curate `AGENTS.md` and Documentation

After preflight and any required rebase, review `AGENTS.md` (and any touched or
directly relevant project documentation such as `CLAUDE.md` or `docs/`).

### Strip irrelevant content

Remove instructions that are:

- Outdated, contradicted by the current codebase, or referring to deleted
  files/tools
- Redundant with linters, formatters, or standard tooling
- Obvious boilerplate that adds token overhead without guiding decisions

### Add only high-impact session learnings

Add an instruction **only** if having it at the start of this session would
have **significantly** saved time, prevented a real mistake, or avoided a
non-obvious pitfall.

- **Include:** Non-obvious build/test quirks, hidden coupling, surprising tool
  flags, or recurring traps discovered the hard way.
- **Exclude:** One-off task details, things already obvious from reading the
  code, or minor preferences.

If nothing meets this bar and nothing needs pruning, leave `AGENTS.md`
untouched.

## Step 3: Commit Changes with `conventional-commits` & Validate

**REQUIRED SUB-SKILL:** Load and follow `conventional-commits` for every commit
(including drafting, running its `validate_commit_msg.py` draft check, and VCS
handling for Git or Jujutsu), plus any repository-specific commit policy in
`AGENTS.md`.

### Split disjoint aspects into separate commits

Inspect the full diff (`git status` / `git diff` or `jj status` / `jj diff`)
and group any remaining changes (including documentation curation from Step 2)
by logical concern before committing:

- Separate `AGENTS.md` / documentation curation from code changes.
- Separate refactors, bug fixes, new features, and config/wiring changes when
  they are independent.
- Each commit should be self-contained and tell a clear story.

### Write meaningful commit messages

- Load `conventional-commits` rather than guessing the format from memory, and
  validate each draft with its validator script before committing.
- Explain **why** the change was made in the body when the subject line alone
  is not enough.

### Validate the rebased branch

For non-queued repositories, **run required affected validation** (linters,
tests, targeted builds) *after* the rebase, conflict resolution, and final
commits, not only before.

- **Queued repositories** (`merge_queue.enabled == true` in
  `~/projects/chief-of-staff/projects.json` or `$YARDMASTER_CONFIG`): run
  **quick checks only** (fast/targeted checks); the merge queue runs the full
  rebase and full check suite. If working on a dispatched bead, also append the
  required handoff to bead notes (`Intent`, `Choices`, `Owner instructions`,
  `How to verify`, plus `Agent` and `Conversation ID` best effort) before
  pushing. `land-it` still stops after creating/updating the PR so the owner
  can review before running `yardmaster add` manually.

## Step 4: Push Safely & Create/Update the Pull Request

After validation passes, execute the push plan and create or update the PR.
If preflight or the push detects divergence, stop rather than overwrite remote work.

### 4.1 Safe push semantics

Generate the exact push command using the `expected_remote_oid` captured during
preflight:

```bash
python3 scripts/land_rebase.py push-plan \
  --remote <remote> \
  --branch <branch> \
  --expected-remote-oid <oid_from_preflight> \
  [--history-rewritten]
```

- **Normal push** (`git push -u <remote> HEAD:<branch>`) when the branch is new
  or no pushed commits were rewritten.
- **Explicit lease push** (`--force-with-lease=<branch>:<expected_oid>` with
  `--force-if-includes`) when authorized history replacement is required. Never
  use unconditional `--force` / `-f`.

If the lease is rejected, stop and inspect the remote branch—someone else or
another job updated it.

### 4.2 Create or update the PR

Create (`gh pr create --base <base>`) or update (`gh pr edit`) the PR using
**both** the commit messages and session context. Use these four headings in
order, as in [PR #265](https://github.com/vdesjardins/nix-config/pull/265):

```markdown
## Summary

<1-3 sentences explaining the overall goal and why this change is needed>

## What Changed

- **`<changed path>`**: <Describe the concrete change; repeat as needed.>

## Why / Context

<Name the Beads issue if applicable. Explain the previous behavior, its impact, and why this approach was chosen.>

## Verification

<Queue mode: quick checks, or post-rebase onto `<remote>/<base>` (`<short base SHA>`)>:
- `<exact command>`: <observed result, including counts when known>.

<State any relevant checks not run or limitations.>
```

## Quick Reference

| Step | Goal | Completion Criterion |
| ---- | ---- | -------------------- |
| 1. Preflight & optional rebase | Safe branch | Preflight passed; non-queued branches rebased and diff checked |
| 2. Curate docs | Keep `AGENTS.md` sharp | Noise removed; only high-impact learnings added against latest upstream |
| 3. Commit & validate | Clean, verified history | Conventional commits; quick checks (queued) or post-rebase checks (non-queued) green |
| 4. Push & PR | Safe, high-signal review | Task branch pushed safely; PR explains what changed, why, and how it was verified; PR URL returned |

## Common Mistakes

- **Stale base:** Running `git pull --rebase` (task upstream) instead of
  rebasing onto freshly fetched `<remote>/<base>`.
- **Assuming `origin/main`:** Ignoring PR metadata or non-default target
  branches/remotes.
- **Skipping post-rebase validation:** Trusting pre-rebase test results after
  replaying commits onto new upstream code.
- **Unconditional force push:** Omitting the explicit
  `--force-with-lease=<branch>:<expected_oid>` lease when updating a rebased
  branch.
- **Destructive recovery:** Auto-stashing dirty edits or discarding rebase
  conflicts instead of stopping cleanly.
