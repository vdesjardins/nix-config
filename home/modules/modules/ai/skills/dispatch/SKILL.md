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

1. **Update the target repository**
   From the target repository root, ensure the base branch is up to date with
   its remote before creating the worktree:

   ```sh
   git -C "$REPO_ROOT" pull --ff-only
   ```

   If `git pull --ff-only` fails (for example, due to uncommitted changes,
   diverged history, or no upstream tracking branch), stop and report the
   blocker to the user rather than forcing a merge or reset.

2. **Resolve the worktree destination**
   Check `worktrees.directory` in
   `${HERDR_APP_HOME:-$HOME/.config/herdr-app}/settings.json`. If unset,
   default to `$HOME/.herdr/worktrees`. The worktree path is:

   ```text
   <worktrees_dir>/<repo_name>/<branch_slug>
   ```

3. **Create the worktree**
   From the target repository root:

   ```sh
   git worktree add -b <name> <worktree_path>
   ```

   If the branch already exists, attach to it without `-b`:

   ```sh
   git worktree add <worktree_path> <name>
   ```

4. **Prepare the launch environment**
   Check for `.envrc` in the target repository's current directory and, after
   creation, in the new worktree. Use the worktree's `.envrc` for the launch;
   approvals in the original checkout do not approve the new path.

   If `<worktree_path>/.envrc` exists, review it and any scripts it sources.
   For a trusted configuration, run `direnv allow <worktree_path>` and prefix
   the agent argv with `direnv exec <worktree_path>`, for example:
   `["direnv", "exec", "<worktree_path>", "pi"]`.
   If trust is uncertain, ask before approving. If approval or environment
   loading fails, report the blocker instead of launching without it.
   If the worktree has no `.envrc`, use the normal agent argv.

5. **Launch the agent in the detected multiplexer**
   Preserve the requested agent and its arguments, wrapping with
   `direnv exec "<worktree_path>"` when a trusted `.envrc` is present.

   - **Rex** (`REX_BLOCK` / `REX_BIN_DIR`):
     Open a new window (tab) in the current session with `rex window new`.
     Pass the initial prompt using the agent's native interactive prompt
     argument (e.g., `pi "<task>"` or `agy -i "<task>"`):

     ```sh
     rex window new "<name>" \
       --cwd "<worktree_path>" \
       --focus=false \
       --json \
       -- pi "<issue URL or work description>"
     ```

     With `direnv`:

     ```sh
     rex window new "<name>" \
       --cwd "<worktree_path>" \
       --focus=false \
       --json \
       -- direnv exec "<worktree_path>" pi "<issue URL or work description>"
     ```

   - **Herdr app** (`HC_TERMINAL_SOCKET` / `HERDR_ENV=1`):
     When wrapping an agent with `direnv exec`, pass its initial prompt using
     its native interactive prompt argument (for Antigravity, `agy -i "<task>"`)
     inside `--argv`, and omit `--task`; do not assume Herdr recognizes the
     agent behind `direnv exec`. The unwrapped default launch is:

     ```sh
     herdr-app do space.new \
       --name "<name>" \
       --folder "<worktree_path>" \
       --argv '["pi"]' \
       --task "<issue URL or work description>" \
       --focus false
     ```

6. **Verify and report back**
   Check the JSON output from `rex window new` (returns window/block IDs) or
   `herdr-app do space.new` (returns `space`, `pane`, and `terminal` IDs, or
   exits 1 with an `error`). Report back concisely with:
   - Multiplexer and window/space name + ID
   - Worktree path and branch
   - Agent started and task dispatched

## Example

User asks: *"Dispatch `<https://github.com/acme/api/issues/42>` to fix the rate
limiter."*

```sh
REPO_ROOT="$(git rev-parse --show-toplevel)"
REPO_NAME="$(basename "$REPO_ROOT")"
SETTINGS="${HERDR_APP_HOME:-$HOME/.config/herdr-app}/settings.json"
WT_ROOT="$(jq -r '.worktrees.directory // empty' "$SETTINGS" 2>/dev/null || true)"
WT_ROOT="${WT_ROOT:-$HOME/.herdr/worktrees}"
WT_ROOT="${WT_ROOT/#\~/$HOME}"

NAME="gh-42"
WT_PATH="$WT_ROOT/$REPO_NAME/$NAME"

git -C "$REPO_ROOT" pull --ff-only
mkdir -p "$(dirname "$WT_PATH")"
git -C "$REPO_ROOT" worktree add -b "$NAME" "$WT_PATH"

# Review .envrc and its sourced scripts before approving this worktree.
TASK="Work on https://github.com/acme/api/issues/42 - fix rate limiter."
USE_DIRENV=0
if test -f "$WT_PATH/.envrc"; then
  direnv allow "$WT_PATH" || exit 1
  direnv exec "$WT_PATH" true || exit 1
  USE_DIRENV=1
fi

if [ -n "${REX_BLOCK:-}" ] || [ -n "${REX_BIN_DIR:-}" ]; then
  if [ "$USE_DIRENV" -eq 1 ]; then
    rex window new "$NAME" --cwd "$WT_PATH" --focus=false --json \
      -- direnv exec "$WT_PATH" pi "$TASK"
  else
    rex window new "$NAME" --cwd "$WT_PATH" --focus=false --json \
      -- pi "$TASK"
  fi
elif [ -n "${HC_TERMINAL_SOCKET:-}" ] || [ "${HERDR_ENV:-}" = "1" ]; then
  if [ "$USE_DIRENV" -eq 1 ]; then
    ARGV="$(jq -cn --arg path "$WT_PATH" --arg task "$TASK" \
      '["direnv", "exec", $path, "pi", $task]')"
    herdr-app do space.new --name "$NAME" --folder "$WT_PATH" \
      --argv "$ARGV" --focus false
  else
    herdr-app do space.new --name "$NAME" --folder "$WT_PATH" \
      --argv '["pi"]' --task "$TASK" --focus false
  fi
else
  echo "Unknown multiplexer; specify rex or herdr-app." >&2
  exit 1
fi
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
