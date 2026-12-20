# Atuin Interactive AI Prompt History Picker (`Ctrl+R`) Across AI Agents

This module configures `Ctrl+R` to open the interactive Atuin picker over
**AI prompt history** (not shell command history) at the prompt of supported
interactive AI coding agents, controlled by
`modules.shell.tools.atuin.historyPicker.agents`.

Prompts are stored in a dedicated Atuin database
(`~/.local/share/atuin/agent-prompts.db`) configured via a Nix-managed Atuin
config directory (`style = "compact"`, `inline_height = 15`, `invert = true`
so the picker opens as a compact 15-line inline drawer with the search bar at
the top), keeping AI prompts completely separate from shell command history
(`history.db`).
Before launching `atuin search -i`, `prompt-history-picker.py` incrementally
imports user prompts from local agent history files (Pi sessions, OpenCode
`prompt-history.jsonl`, Claude Code `history.jsonl`, Codex `history.jsonl`, and
Antigravity CLI `history.jsonl`).

Selected entries are inserted into the prompt editor without executing them
(any `__atuin_accept__:` prefix emitted by Atuin on `Enter` is stripped), and
cancelling (`Esc` / `Ctrl+C`) leaves the current draft untouched.

## Agent Coverage & Keybinding Conflicts

| Agent | Status | Implementation / Notes |
|---|---|---|
| **Claude Code** (`2.1.346`) | Built-in native (not Atuin) | `Ctrl+R` uses Claude Code's own built-in `history:search` (`bck-i-search` over `~/.claude/history.jsonl`), not Atuin. Atuin is only wired for Bash tool recording (`atuin hook claude-code`) and MCP (`atuin mcp`). Claude Code does not expose a TUI plugin or keybinding action to spawn an external picker, so no duplicate binding is added. |
| **Pi** (`1.10.0`) | Supported | Installed as `~/.pi/agent/extensions/atuin-history-picker.ts`. Records interactive prompts via `pi.on("input")`, registers `ctrl+r`, suspends the TUI via `ctx.ui.custom` + `tui.stop()`/`tui.start()`, and updates the editor via `ctx.ui.setEditorText()`. **Native conflict**: Pi binds `app.session.rename` to `ctrl+r` by default (non-reserved, but triggers a startup conflict warning). This module rebinds `app.session.rename` to `alt+r` via `lib.mkDefault` when Pi is in `historyPicker.agents`. |
| **OpenCode** (`opencode2` `2.5.1`) | Supported | Installed as `~/.config/opencode/plugins/atuin-history/tui.ts` (auto-discovered as a V2 TUI plugin). Registers a base-mode keymap layer (`priority: 10`) active only when `api.renderer.currentFocusedEditor` is focused, suspends via `api.renderer.suspend()`/`resume()`, and writes to the focused editor. **Native conflict**: OpenCode binds `session.rename` to `ctrl+r` in the base layer and in the session list modal. Because our layer uses higher priority in the base mode only, `Ctrl+R` opens Atuin at the prompt while modal dialogs (such as the session list) retain their native `Ctrl+R` rename binding. |
| **Codex** (`0.177.3`) | Upstream blocker | Codex's `[tui.keymap]` only maps keys to a fixed Rust enum of built-in actions (`KeymapActionId`). There is no TUI plugin/extension API, no hook event for prompt keybindings, and no action to spawn an external picker and write back to the composer. `Ctrl+R` is natively bound to `tui.keymap.composer.history_search_previous`, which searches Codex's own `~/.codex/history.jsonl` rather than Atuin. |
| **Antigravity CLI** (`agy` `1.5.30`) | Upstream blocker | `keybindings.json` maps keys only to a fixed Go `keybindings.Action` enum, and `agy` plugins only provide skills, hooks, commands, and MCP servers—there is no TUI plugin or external-picker keybinding API. |
| **OpenClaw** (`2026.9.5`) | Upstream blocker | Primarily a gateway/chat service; its interactive `tui`/`chat` client does not expose a TUI plugin or custom keybinding command API. |
