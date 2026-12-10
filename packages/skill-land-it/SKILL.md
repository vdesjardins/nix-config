---
name: land-it
description: Use when finishing a task or feature branch and preparing to land changes—pruning and updating AGENTS.md/docs, splitting work into conventional commits, and opening a pull request.
---

# Land It

## Overview

A structured 3-step workflow to cleanly finish a coding session and open a pull
request:

1. **Curate `AGENTS.md` and documentation** — remove noise, add only
   high-impact session learnings.
2. **Commit in focused, conventional commits** — follow the
   `conventional-commits` skill and split disjoint concerns.
3. **Open a pull request** — synthesize commit messages and session context
   into a clear "what and why" PR description.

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

**Bar for inclusion:**

- **Include:** Non-obvious build/test quirks, hidden coupling, surprising tool
  flags, or recurring traps discovered the hard way.
- **Exclude:** One-off task details, things already obvious from reading the
  code, or minor preferences.

If nothing meets this bar and nothing needs pruning, leave `AGENTS.md`
untouched.

## Step 2: Commit Changes with `conventional-commits`

Follow the `conventional-commits` skill for formatting and VCS handling (Git or
Jujutsu), plus any repository-specific commit policy in `AGENTS.md` (such as
emoji prefixes).

### Split disjoint aspects into separate commits

Inspect the full diff (`git status` / `git diff` or `jj status` / `jj diff`)
and group changes by logical concern before committing:

- Separate `AGENTS.md` / documentation curation from code changes.
- Separate refactors, bug fixes, new features, and config/wiring changes when
  they are independent.
- Each commit should be self-contained and tell a clear story.

**Never** dump unrelated changes into a single commit just to finish faster.

### Write meaningful commit messages

- Follow `<type>(<scope>): <description>` (with repo emoji prefix if configured
  in `AGENTS.md`).
- Explain **why** the change was made in the body when the subject line alone
  is not enough.

## Step 3: Create the Pull Request

1. Ensure the branch is pushed to the remote (e.g., `git push -u origin HEAD`
   or `jj git push`).
2. Create the PR using `gh pr create` (or the repository's configured PR tool).
3. Craft the PR title and body using **both** the commit messages and the
   current session context.

### PR Description Structure

```markdown
## Summary

<!-- 1-3 sentences explaining the overall goal and why this change is needed -->

## What Changed

<!-- Bullet list of key changes, grouped logically from the commits -->

## Why / Context

<!-- Motivation, trade-offs, or non-obvious decisions from the session -->

## Verification

<!-- Exact commands run and what was verified (or what could not be run) -->
```

## Quick Reference

| Step | Goal | Key Rule |
| ---- | ---- | -------- |
| 1. Curate docs | Keep `AGENTS.md` sharp | Strip noise; add only learnings that would have helped **significantly** |
| 2. Commit | Clean, atomic history | Follow `conventional-commits`; split disjoint aspects into separate commits |
| 3. Open PR | High-signal review context | Synthesize commit messages + session context into what changed and why |

## Common Mistakes

- **Bloating `AGENTS.md`:** Adding every minor detail from the session instead
  of only high-impact gotchas.
- **Monolithic commits:** Committing doc updates, refactors, and feature work
  together instead of splitting disjoint concerns.
- **Thin PR descriptions:** Pasting a raw `git log` or listing files without
  explaining *why* the changes were made.
- **Skipping verification notes:** Omitting what was actually tested vs.
  untested in the PR description.
