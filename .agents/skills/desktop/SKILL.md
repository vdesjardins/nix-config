---
name: desktop
description: Use when changing window managers, keybindings, terminals, multiplexers, desktop widgets or browser tooling.
---

# Desktop and terminal

Follow these ADRs; to change a decision, supersede its ADR:

- [Unified pane keybindings across terminals and multiplexers](../../../docs/adr/0008-unified-pane-keybindings.md)
- [Terminal Browser skill-only integration and inline 30 fps render defaults](../../../docs/adr/0009-terminal-browser-skill-and-render-defaults.md)
- [Leaf writable Rex config copy and manual plan review](../../../docs/adr/0010-leaf-writable-rex-state-and-manual-plan-review.md)
- [Firefox session-restore daemon process isolation and resigned extensions](../../../docs/adr/0011-firefox-session-restore-daemon-isolation.md)

## Pane keybindings

Keep one scheme across every tool with panes: `h` left, `j` down, `k` up, `l`
right.

| Action | Keys | tmux | Rex | Herdr TUI | herdr-app | Ghostty |
| --- | --- | --- | --- | --- | --- | --- |
| Focus pane | `Ctrl+hjkl` | yes | yes | yes | yes | yes |
| Resize (fine / coarse) | `Alt+hjkl` / `Alt+Shift+hjkl` | prefix `Z` mode | yes | prefix `Z` mode | yes | yes |
| Move (swap) | `Ctrl+Alt+hjkl` | yes | yes | yes | yes | no action exists |

- In Rex only, `Ctrl+Alt+hjkl` on a pane already at that window edge gives it
  the whole edge, which changes its split orientation (`pane-move.lua`). The
  Herdr TUI and herdr-app have no action that does this.
- Keep `Ctrl+Alt+h/j` excluded from fcitx5 hint triggers.
- Moving a pane to another tab or window has no direction key.

## Quick select

`Ctrl+Space f` labels on-screen matches in Rex, the Herdr TUI and herdr-app: a
lower-case hint copies, an upper-case one also pastes. All three read their
patterns from `lib/quick-select.nix`; keep each expression valid in Python `re`,
Rust `regex` and JavaScript. Rex runs `quick_select.py`, the TUI the pinned
`herdr-tiny-fingers`, herdr-app its own mod (the app loads no TUI plugins).

The Herdr TUI and herdr-app are configured separately, and herdr-app is the one
in daily use: cover it whenever a request says "herdr".

## Niri

- `niri msg` reads a numeric workspace name as an index. From scripts, look up
  the index on the right output, or send the workspace id over `NIRI_SOCKET`.

## Read before changing

| Area | Rule | Details |
| --- | --- | --- |
| Niri workspace moves | Moves keep focus in place (`focus=false`), in binds and in session restore | [README](../../../home/modules/modules/desktop/window-managers/niri/README.md) |
| Waybar media widget | Use native MPRIS; no polling script | [README](../../../home/modules/modules/desktop/extensions/waybar/README.md) |
| Atuin `Ctrl+R` picker | Only agents with a plugin API can bind it; work Mac never syncs | [README](../../../home/modules/modules/shell/tools/atuin/README.md) |
| Leaf | Rex config is a writable state copy; no automatic plan hooks | [README](../../../home/modules/modules/shell/tools/leaf/README.md) |
| Terminal Browser | Its JSON config is read-only: change settings in Nix; agent skill off by default | [README](../../../home/modules/modules/shell/tools/terminal-browser/README.md) |
| `gtm` GPU monitor | Enable only on hosts whose GPU runs real workloads | [README](../../../home/modules/modules/shell/tools/gputaskman/README.md) |
| Firefox window identity | Bump the manifest version for every change; AMO signs a version once | [README](../../../packages/desktop-session-restore-firefox-extension/README.md) |
