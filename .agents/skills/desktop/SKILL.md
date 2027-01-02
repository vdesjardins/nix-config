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
- [Unified Niri-only Quickshell desktop shell](../../../docs/adr/0023-unified-quickshell-desktop-shell.md)
- [Shared loopback picker helper and generic Blood plugin for Switchblade](../../../docs/adr/0024-shared-switchblade-picker-helper.md)

## Pane keybindings

Keep one scheme across every tool with panes: `h` left, `j` down, `k` up, `l`
right.

| Action | Keys | tmux | Rex | Herdr TUI | herdr-app | Ghostty |
| --- | --- | --- | --- | --- | --- | --- |
| Focus pane | `Ctrl+hjkl` | yes | yes | yes | yes | yes |
| Resize (fine / coarse) | `Alt+hjkl` / `Alt+Shift+hjkl` | prefix `Z` mode | yes | prefix `Z` mode | yes | yes |
| Move (swap / column) | `Ctrl+Alt+hjkl` | yes | yes | yes | yes | no action exists |
| Consume / expel pane | `Ctrl+Alt+[` / `Ctrl+Alt+]` | no | yes | no | no | no |

- In Rex only (`pane-move.lua`), `Ctrl+Alt+hjkl` and `Ctrl+Alt+[` / `Ctrl+Alt+]`
  follow Niri's column model; the Herdr TUI and herdr-app have no action for
  whole-column moves or consume/expel:
  - `Ctrl+Alt+h/l` moves the whole column (every pane stacked in it) left or
    right, carrying column widths and internal vertical ratios; at the window
    edge it is a no-op.
  - `Ctrl+Alt+j/k` moves the focused pane down or up within its column,
    preserving pane heights; at the top/bottom edge it is a no-op.
  - `Ctrl+Alt+[` / `Ctrl+Alt+]` mirrors Niri's `consume-or-expel-window-left` /
    `right`: when the pane is alone in its column, it consumes into the
    neighbouring column (appending to its vertical stack and giving the freed
    width to that column); when stacked, it expels the pane into its own new
    column on that side. `Ctrl+Space [` remains `pane.copy_mode`.
  - Columns are the outermost side-by-side split around the pane.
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
| Quickshell shell | The Niri bar and notification daemon; Waybar and Dunst only cover Hyprland and Sway (`skipDesktops`) | [README](../../../home/modules/modules/desktop/extensions/quickshell/README.md) |
| Switchblade | Opt-in launcher; no window commands on Niri | [README](../../../home/modules/modules/desktop/extensions/switchblade/README.md) |
| Switchblade picker | Shared socket-activated helper and generic Blood WASM plugin; regular-file install and 0600 CBOR secret store | [README](../../../home/modules/modules/desktop/extensions/switchblade-picker/README.md) |
| Isocast recorder | Software H.264 only on AMD; wrapped helpers must keep their file names | [README](../../../home/modules/modules/desktop/video/isocast/README.md) |
| Waybar media widget | Use native MPRIS; no polling script | [README](../../../home/modules/modules/desktop/extensions/waybar/README.md) |
| Atuin `Ctrl+R` picker | Only agents with a plugin API can bind it; work Mac never syncs | [README](../../../home/modules/modules/shell/tools/atuin/README.md) |
| Kanata on dev-mac | Test in the foreground and verify recovery before enabling launchd | [README](../../../home/modules/modules/darwin/kanata/README.md) |
| Leaf | Rex config is a writable state copy; no automatic plan hooks | [README](../../../home/modules/modules/shell/tools/leaf/README.md) |
| Terminal Browser | Its JSON config is read-only: change settings in Nix; agent skill off by default | [README](../../../home/modules/modules/shell/tools/terminal-browser/README.md) |
| `gtm` GPU monitor | Enable only on hosts whose GPU runs real workloads | [README](../../../home/modules/modules/shell/tools/gputaskman/README.md) |
| Firefox window identity | Bump the manifest version for every change; AMO signs a version once | [README](../../../packages/desktop-session-restore-firefox-extension/README.md) |
