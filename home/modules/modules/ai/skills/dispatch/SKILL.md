---
name: dispatch
description: "Use when dispatching tasks, issues, or work items to coding agents in isolated worktrees via Rex or Herdr app (herdr-app), when the work is already selected, including requests prefixed with task, agent, or dispatch."
---

# Dispatch

## Overview

Launch an explicitly selected ticket or one-off task in an isolated Git
worktree, with a named Rex session or Herdr space and a clear starting prompt.
Chief of Staff chooses which work to schedule automatically. Direct dispatches
neither check nor consume automatic scheduling capacity, and do not apply the
scheduler's dependency checks.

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
- **Focus:** Keep the user in their current session/space (`rex new` never moves
  focus; `--focus false` in Herdr) unless they ask to switch to the new one.
- **Base ref:** current default branch / `HEAD` of the target repository.

## Naming the Worktree and Session/Space

Pick a short, lowercase, URL-safe name:

| Source | Naming Convention | Example |
| --- | --- | --- |
| Jira | Issue key (lowercase) | `eng-123` |
| GitHub issue | `gh-<number>` or `<number>-<short-slug>` | `gh-42` |
| Beads | Beads issue ID | `bd-a1b2` |
| Ad-hoc description | Short kebab-case slug (2–4 words) | `fix-login-timeout` |

With `--ticket`, the helper derives the name from the tracker; omit `--name`.
Use `<name>` for the branch and worktree folder (replacing `/` with `-` in the
worktree folder name, matching Herdr's convention). The Rex session or Herdr
space display name appends the launched agent: `<name> (<agent>)` (for example,
`nix-uic (agy)` or `nix-csu.4 (claude)`). Only the multiplexer display name
includes the agent suffix; the branch and worktree folder stay `<name>`.
Re-dispatching the same worktree with another agent gets the new agent in its
session/space name.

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
- `6` — Automatic dispatch deferred: every candidate quota pool is known below
  the configured minimum. Do not retry with an explicit agent automatically.

1. **Preview (optional) and run the helper**
   Pass `--dry-run` first when you want to verify the resolved multiplexer,
   worktree path, `.envrc` status, and exact launch command without mutating
   Git or launching anything:

   ```sh
   scripts/dispatch_worktree.py \
     --repo "$REPO_ROOT" \
     --ticket "<ticket ref>" \
     --dry-run
   ```

   **Always pass `--ticket` when the work has a ticket** (bead id, GitHub issue
   URL or number, Linear or Jira key/URL). The helper then fetches the ticket
   to build the prompt, claims it before launching the agent, and appends a
   handoff instruction (leave the bead for wrap-up to close, `Closes #N`, ...).
   Use `--task "<description>"` alone only for ad-hoc work with no ticket; with
   `--ticket` it adds extra instructions. `--name` is optional with `--ticket`.

   The tracker comes from `--tracker`, then the URL host, then the project's
   `tracker` field and the `prefixes` map in
   `${XDG_CONFIG_HOME:-~/.config}/dispatch/projects.json` (override with
   `DISPATCH_CONFIG`):

   ```json
   {"prefixes": {"ENG": "linear"}, "projects": {"nix-config-git": {"tracker": "beads"}}}
   ```

   Beads, Linear and Jira keys look alike. If the helper exits `2` with
   `"needs_tracker": true`, **ask the user** which tracker owns the ticket and
   re-run with `--tracker beads|github|linear|jira`; never guess. Beads and
   GitHub are implemented; Linear and Jira only name the work and report
   `claimed: false`.

   Then run without `--dry-run` to:
   - Claim the ticket (after the `.envrc` gate, before launching). A failed
     claim never blocks dispatch: the JSON has `claimed: false` and
     `claim_reason`
   - Update the target repository (`git pull --ff-only`, unless `--skip-pull`)
   - Use `$HOME/.worktrees` for new worktrees (override with
     `DISPATCH_WORKTREES_ROOT`, which accepts `~/`). For Herdr app only, a
     nonempty `worktrees.directory` in
     `${HERDR_APP_HOME:-$HOME/.config/herdr-app}/settings.json` takes precedence.
   - Reuse the branch's registered linked worktree regardless of its location.
     Otherwise, sanitize the branch slug (`/` → `-`) and create the worktree
     with `git worktree add`.
   - Check `<worktree_path>/.envrc` without auto-approving
   - Build safe JSON argv and launch the agent in a new session (`rex new`) or
     in `herdr-app` (`--focus false`) named `<name> (<agent>)`
   - Append one JSON Lines record to
     `${XDG_STATE_HOME:-~/.local/state}/dispatch/dispatches.jsonl` on every
     successful launch (never on `--dry-run` or failed launches)

   Pass `--agent <agent>` (default `pi`) and repeatable `--agent-arg=<arg>`
   (e.g., `--agent agy --agent-arg=-i`), `--ref <ref>` to record an explicit
   ticket reference in the log without tracker lookup, `--multiplexer
   rex|herdr-app` to override auto-detection, or `--focus` if the user
   explicitly asked to switch to the new session/space.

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
   - Multiplexer and session/space name + ID
   - Worktree path and branch
   - Agent started and task dispatched
   - Whether the ticket was claimed; if `claimed` is false, state the
     `claim_reason` (and any `fetch_warning`) so the user can claim it by hand

## Automatic agent selection

Use `--agent auto` only when the caller opts in. In `dispatch/projects.json`
(the same file used for tracker routing), add an ordered candidate list:

```json
{"auto_agent":{"candidates":["pi","codex","claude"],"minimum_remaining_percent":20}}
```

Omitting `mode` starts in **shadow**: `auto_agent` in the result reports the
recommended `selected` agent and `reason`, but dispatch still launches `pi`.
Review shadow decisions in the actual launch environment before setting
`"mode":"enforce"`. Enforcement launches the recommendation or returns exit
`6` before creating a worktree or claiming the ticket. The result contains
only agent/pool names, quota status and percentages, not Tokscale records.

Rank pools by their lowest applicable fresh window; any fresh window below
the minimum excludes its pool, even if another window is missing. Incomplete
pools without a known low window are fallback candidates. Pi and Codex share
one pool. Ties rotate among pools and then among agents in the chosen pool;
only successful enforced launches advance rotation, not previews or failures.
Quota is observed in the helper's environment. Use an explicit agent if the
multiplexer or worktree's `.envrc` changes the quota account or provider.

`--agent-arg` requires an explicit agent. To pin a candidate's model, set
`auto_agent.models` (e.g., `{"claude":"Sonnet","agy":"Gemini Neon (Medium)"}`);
enforcement passes those models at launch. Without a pinned model, `agy` is
unknown, as is Claude when it reports model-specific caps. The helper does
not read agent credential files.

A scheduler can pass `--agent auto` after it chooses a ticket. On quota
deferral, leave the ticket for a later attempt rather than retrying with an
explicit agent.

## Dispatch Log and `dispatch-ls`

Every successful launch appends one JSON object to
`${XDG_STATE_HOME:-~/.local/state}/dispatch/dispatches.jsonl` (override with
`DISPATCH_LOG`). Each record captures the UTC ISO 8601 `timestamp`,
`repo_root`, `repo_name`, `name`, `branch`, `ref`, `worktree_path`, `agent`,
`agent_args`, `multiplexer`, `space_id`, `terminal_id`, and the verbatim
`task` passed via `--task` (without parsing or depending on any tracker).
Re-dispatching the same worktree with another agent appends a new record so
the full agent history is preserved.

Use `dispatch-ls` (installed on `PATH`, or run `scripts/dispatch_ls.py`
directly) to inspect recorded dispatches newest-first:

```sh
dispatch-ls                         # all dispatches, newest first
dispatch-ls --repo nix-config-git   # filter by repository
dispatch-ls --agent claude          # filter by agent
dispatch-ls --name nix-av8          # full history for one worktree/ref
dispatch-ls --by-agent              # most recent dispatch per agent
dispatch-ls --limit 10 --json       # machine-readable output
```

## Example

User asks: *"Dispatch `<https://github.com/acme/api/issues/42>` to fix the rate
limiter."*

```sh
scripts/dispatch_worktree.py \
  --repo "$(git rev-parse --show-toplevel)" \
  --ticket "https://github.com/acme/api/issues/42"
```

If the repository contains `.envrc`, the first run creates the worktree and
exits `3` with `envrc_path` in JSON stdout. After reviewing `.envrc` (and
confirming with the user if trust is uncertain), re-run with `--allow-envrc`:

```sh
scripts/dispatch_worktree.py \
  --repo "$(git rev-parse --show-toplevel)" \
  --ticket "https://github.com/acme/api/issues/42" \
  --allow-envrc
```

## Common Mistakes

- **Creating a worktree from a stale base branch:** Always update the target
  repository root (`git pull --ff-only`) before creating the worktree so the
  new branch starts from the latest remote state.
- **Launching an agent in the main checkout instead of a new worktree:** Always
  create an isolated worktree so parallel agents do not collide on working tree
  state.
- **Stealing focus:** Omitting `--focus false` (Herdr)
  yanks the user out of their current session/space. Only omit it when the user
  asks to jump to the new one.
- **Guessing missing details:** If the user says "spin up an agent for the auth
  bug" without specifying which repo or enough context, ask first.
- **Using the wrong agent:** Default to `pi` unless the user explicitly asks
  for another agent.
