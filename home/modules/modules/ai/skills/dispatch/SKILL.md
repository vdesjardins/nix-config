---
name: dispatch
description: "Use when dispatching tasks, issues, or work items to coding agents in isolated worktrees via Rex or Herdr app (herdr-app), including Chief of Staff requests or requests prefixed with task, agent, or dispatch."
---

# Dispatch

## Overview

Act as a Chief of Staff who dispatches work to a team of coding agents in
isolated Git worktrees using the active terminal multiplexer (`rex` or
`herdr-app`). Every dispatched task gets its own worktree, its own named Rex
window or Herdr space, and a clear starting prompt.

## Request Aliases

Treat `task <work>`, `agent <work>`, and `dispatch <work>` as requests to
run this dispatch workflow. These are natural-language aliases, not registered
slash commands. For example, `task fix issue #242`, `agent agy: review the
validation skill`, and `dispatch investigate Dagu webhooks`.
Use an explicitly named agent; otherwise default to `pi`. A bare alias without
work still requires asking for the task. Ordinary mentions of tasks or agents
are not dispatch requests.

## Required Information

Before creating a worktree or launching an agent, ensure you have:

1. **Work to do** — an issue URL (GitHub, Jira, etc.), a task ID (Beads, Jira,
   GitHub issue number), or a clear description of the work.
2. **Target repository** — inferred from the current directory if inside a Git
   repo; otherwise ask the user.

If either is missing or ambiguous, **ask the user before acting**. Do not
invent a task description or guess the repository.

Defaults (do not ask unless the user mentions them):

- **Multiplexer:** Auto-detected from the current environment:
  - **Rex** if `REX_BLOCK` (or `REX_BIN_DIR`) is set.
  - **Herdr app** if `HC_TERMINAL_SOCKET` or `HERDR_ENV=1` is set.
  - Override if the user explicitly asks for `rex` or `herdr-app`. If neither is
    detected (or both are set and ambiguous), ask the user which multiplexer to
    use.
- **Agent:** `pi`. Override if the user specifies another agent (e.g., `claude`,
  `codex`, `opencode`, `agy`).
- **Focus:** Keep the user in their current window/space (`--focus=false` in
  Rex, `--focus false` in Herdr) unless they ask to switch to the new one.
- **Base ref:** current default branch / `HEAD` of the target repository.

## Naming the Worktree and Window/Space

Pick a short, lowercase, URL-safe name:

| Source | Naming Convention | Example |
| --- | --- | --- |
| Jira | Issue key (lowercase) | `eng-123` |
| GitHub issue | `gh-<number>` or `<number>-<short-slug>` | `gh-42` |
| Beads | Beads issue ID | `bd-a1b2` |
| Ad-hoc description | Short kebab-case slug (2–4 words) | `fix-login-timeout` |

Use the same name for the branch, worktree folder, and Rex window / Herdr space
name. If the branch contains `/`, replace `/` with `-` in the worktree folder
name (matching Herdr's convention).

## Dispatch Workflow

Use the bundled stdlib-only helper `scripts/dispatch_worktree.py` (resolved
relative to this skill directory) to execute Steps 1–5 deterministically with
safe quoting, JSON stdout, and fail-closed exit codes:

- `0` — Success (or `--dry-run` preview succeeded)
- `2` — Usage, validation, or configuration error (missing/ambiguous
  multiplexer, malformed `settings.json`, invalid slug, or non-Git repo)
- `3` — Human approval gate required (untrusted `<worktree_path>/.envrc`
  detected; the helper never auto-approves `.envrc`)
- `4` — External command failure (`git pull --ff-only`, `git worktree add`,
  `direnv`, `rex`, or `herdr-app`)

1. **Preview (optional) and run the helper**
   Pass `--dry-run` first when you want to verify the resolved multiplexer,
   worktree path, `.envrc` status, and exact launch command without mutating
   Git or launching anything:

   ```sh
   python3 scripts/dispatch_worktree.py \
     --repo "$REPO_ROOT" \
     --name "<name>" \
     --task "<issue URL or work description>" \
     --dry-run
   ```

   Then run without `--dry-run` to:
   - Update the target repository (`git pull --ff-only`, unless `--skip-pull`)
   - Resolve `worktrees.directory` from
     `${HERDR_APP_HOME:-$HOME/.config/herdr-app}/settings.json` (defaulting to
     `$HOME/.herdr/worktrees`) and sanitize the branch slug (`/` → `-`)
   - Create the worktree (`git worktree add -b <name> <worktree_path>`, or
     attach to an existing local branch without `-b`)
   - Check `<worktree_path>/.envrc` without auto-approving
   - Build safe JSON argv and launch the agent in `rex` (`--focus=false`) or
     `herdr-app` (`--focus false`)

   Pass `--agent <agent>` (default `pi`) and repeatable `--agent-arg=<arg>`
   (e.g., `--agent agy --agent-arg=-i`), `--multiplexer rex|herdr-app` to
   override auto-detection, or `--focus` if the user explicitly asked to switch
   to the new window/space.

2. **Handle the `.envrc` approval gate (exit code `3`)**
   Approvals in the original checkout do not approve the new worktree path. If
   `scripts/dispatch_worktree.py` exits with code `3` and
   `"needs_envrc_approval": true`:
   - Inspect `envrc_path` and any scripts it sources.
   - If trust is uncertain, **ask the user before approving**.
   - Once trusted, re-run the same command with `--allow-envrc`. The helper
     reuses the already-created worktree, runs `direnv allow <worktree_path>`
     and `direnv exec <worktree_path> true`, and wraps the agent argv with
     `direnv exec <worktree_path>` (for `herdr-app`, passing the prompt inside
     `--argv` and omitting `--task`).
   - If approval or environment loading fails (exit `4`), report the blocker
     instead of launching without it.

3. **Verify and report back**
   Inspect the JSON object printed to stdout (`multiplexer`, `worktree_path`,
   `branch`, `launch_output`). Report back concisely with:
   - Multiplexer and window/space name + ID
   - Worktree path and branch
   - Agent started and task dispatched

## Example

User asks: *"Dispatch `<https://github.com/acme/api/issues/42>` to fix the rate
limiter."*

```sh
python3 scripts/dispatch_worktree.py \
  --repo "$(git rev-parse --show-toplevel)" \
  --name "gh-42" \
  --task "Work on https://github.com/acme/api/issues/42 - fix rate limiter."
```

If the repository contains `.envrc`, the first run creates the worktree and
exits `3` with `envrc_path` in JSON stdout. After reviewing `.envrc` (and
confirming with the user if trust is uncertain), re-run with `--allow-envrc`:

```sh
python3 scripts/dispatch_worktree.py \
  --repo "$(git rev-parse --show-toplevel)" \
  --name "gh-42" \
  --task "Work on https://github.com/acme/api/issues/42 - fix rate limiter." \
  --allow-envrc
```

## Common Mistakes

- **Creating a worktree from a stale base branch:** Always update the target
  repository root (`git pull --ff-only`) before creating the worktree so the
  new branch starts from the latest remote state.
- **Launching an agent in the main checkout instead of a new worktree:** Always
  create an isolated worktree so parallel agents do not collide on working tree
  state.
- **Stealing focus:** Omitting `--focus=false` (Rex) or `--focus false` (Herdr)
  yanks the user out of their current window/space. Only omit it when the user
  asks to jump to the new one.
- **Guessing missing details:** If the user says "spin up an agent for the auth
  bug" without specifying which repo or enough context, ask first.
- **Using the wrong agent:** Default to `pi` unless the user explicitly asks
  for another agent.
