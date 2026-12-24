---
area: agents-mcp
status: accepted
date: 2026-12-23
---

# Dedicated unsynced Atuin database for AI prompt history picker

Interactive `Ctrl+R` AI prompt search uses a dedicated, never-synced Atuin
database (`~/.local/share/atuin/agent-prompts.db`) and is wired only into agents
that expose a TUI extension or keymap plugin API (Pi and OpenCode). Agents
without an external-picker API stay on their native `Ctrl+R` search rather than
being wrapped in a PTY interceptor.

## Considered Options

- **Sharing shell `history.db`** — mixes natural-language prompts with shell
  commands and would upload AI prompts to the synced Atuin server.
- **PTY wrapper for unsupported agents** — fragile terminal state handling and
  conflicts with built-in `Ctrl+R` search in Claude Code, Codex, Antigravity
  CLI, and OpenClaw, none of which expose a TUI plugin API to spawn an external
  picker and write back to the composer.

## Consequences

- Selected prompts are inserted into the editor without auto-executing (any
  `__atuin_accept__:` prefix is stripped), and `prompt-history-picker.py`
  incrementally imports local history from all five agents before opening Atuin.
- Pi's native `ctrl+r` (`app.session.rename`) is rebound to `alt+r` via
  `lib.mkDefault` to avoid a startup conflict warning; OpenCode registers a
  priority-10 base-mode keymap layer so modal dialogs keep their native `Ctrl+R`
  rename binding.
- `agent-prompts.db` explicitly disables sync in its own Atuin config, and
  shell-history sync remains per-host opt-in (permanently disabled on the work
  Mac).
