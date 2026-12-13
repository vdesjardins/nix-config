---
name: land-it
description: Use when finishing a task or feature branch and preparing to land changes—curating AGENTS.md/docs, splitting work into conventional commits, rebasing onto the latest target branch, and opening or updating a pull request.
---

# Land It

## Overview

Invoking `land-it` requests all four steps for the current task branch,
including pushing it and opening or updating its PR without another approval
prompt. Honor explicit limits such as “local only” or “do not push.”

1. **Curate `AGENTS.md` and documentation** — remove noise, add only
   high-impact session learnings.
2. **Commit in focused, conventional commits** — follow `conventional-commits`
   and split disjoint concerns.
3. **Full rebase onto the latest target branch & re-validate** — replay all
   task commits onto the freshly fetched PR target/base branch, inspect the
   rewritten diff, and rerun affected validation.
4. **Push safely & create/update the pull request** — publish the validated
   task branch and return its PR URL. Stop there; merging and deployment are
   outside this workflow.

## Step 1: Curate `AGENTS.md` and Documentation

Before committing, review `AGENTS.md` (and any touched or directly relevant
project documentation such as `CLAUDE.md` or `docs/`).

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

## Step 2: Commit Changes with `conventional-commits`

Follow the `conventional-commits` skill for formatting and VCS handling (Git or
Jujutsu), plus any repository-specific commit policy in `AGENTS.md`.

### Split disjoint aspects into separate commits

Inspect the full diff (`git status` / `git diff` or `jj status` / `jj diff`)
and group changes by logical concern before committing:

- Separate `AGENTS.md` / documentation curation from code changes.
- Separate refactors, bug fixes, new features, and config/wiring changes when
  they are independent.
- Each commit should be self-contained and tell a clear story.

### Write meaningful commit messages

- Follow `<type>(<scope>): <description>` (with repo emoji prefix if configured
  in `AGENTS.md`).
- Explain **why** the change was made in the body when the subject line alone
  is not enough.

## Step 3: Full Rebase onto Latest Target Branch & Re-validate

A **full rebase** replays every commit on the task branch onto the freshly
fetched intended target branch (`<remote>/<base>`). Do **not** confuse this
with `git pull --rebase` against the task branch's own upstream, which only
replays onto the stale task upstream and leaves the branch behind the target.

### 3.1 Resolve `<remote>` and `<base>`

Determine the real target branch—never assume `origin/main`:

1. If an open PR exists, read its base branch:
   `gh pr view --json baseRefName,headRefName,headRefOid`
2. Otherwise use the user's stated target or the remote's default branch
   (`git symbolic-ref refs/remotes/<remote>/HEAD`).

### 3.2 Run preflight and rebase

Run the bundled helper via Python (from the skill directory):

```bash
python3 scripts/land_rebase.py preflight --remote <remote> --base <base>
python3 scripts/land_rebase.py rebase --remote <remote> --base <base>
```

Preflight verifies a clean worktree, no ongoing rebase/merge, a named non-shared
branch (and flags Jujutsu repos), fetches `<remote>/<base>` and any task
upstream, and rejects unexpected remote divergence so collaborator work is
never overwritten. Never auto-stash, drop edits, or discard conflicts.

- **`up_to_date`:** Branch already contains `<remote>/<base>`; no rebase needed.
- **`rebase_conflict`:** Stop immediately. Follow conflict recovery in
  [references/rebase-workflow.md](references/rebase-workflow.md).
- **`target_advanced`:** Remote target moved again during rebase; do not enter
  an unbounded retry loop (see
  [references/rebase-workflow.md](references/rebase-workflow.md)).

For Jujutsu repositories, conflict handling, upstream divergence, and other
edge cases, read [references/rebase-workflow.md](references/rebase-workflow.md).

### 3.3 Post-rebase inspection and validation

When commits were replayed:

1. Inspect the rewritten diff (`git diff <remote>/<base>...HEAD` and
   `git range-diff <old_head> <new_head>` if helpful).
2. **Rerun required affected validation** (linters, tests, targeted builds)
   *after* the rebase, not only before.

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

Post-rebase onto `<remote>/<base>` (`<short base SHA>`):
- `<exact command>`: <observed result, including counts when known>.

<State any relevant checks not run or limitations.>
```

## Quick Reference

| Step | Goal | Completion Criterion |
| ---- | ---- | -------------------- |
| 1. Curate docs | Keep `AGENTS.md` sharp | Noise removed; only high-impact learnings added |
| 2. Commit | Clean, atomic history | Disjoint changes split into conventional commits |
| 3. Rebase & validate | Current, verified history | Replayed onto latest `<remote>/<base>`; diff checked; post-rebase checks green |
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
