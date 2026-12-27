---
area: desktop
status: accepted
date: 2026-12-23
---

# Unified pane keybindings across terminals and multiplexers

Every tool with panes (tmux, Rex, Herdr TUI, herdr-app, and Ghostty) shares one
Vim-direction keybinding scheme: `Ctrl+hjkl` to focus, `Alt+hjkl` /
`Alt+Shift+hjkl` to resize, and `Ctrl+Alt+hjkl` to swap with a neighbour. This
keeps muscle memory consistent across nested terminals and multiplexers, while
accepting tool-specific gaps rather than inventing divergent per-tool chords.

## Considered Options

- **Tool-specific default bindings** — high friction and frequent mistakes when
  switching between Ghostty, Rex, tmux, and Herdr.
- **Dropping Ghostty or waiting for upstream split-swap support** — unnecessary
  when Rex or tmux already provides split swapping inside Ghostty.

## Consequences

- **Ghostty cannot bind `Ctrl+Alt+hjkl`**: `ghostty +list-actions` has no split
  swap or move action; use Rex or tmux inside Ghostty when pane swapping is
  needed.
- **Edge moves are Rex only**: where no neighbour lies on that side, Rex gives
  the pane the whole window edge, changing its split orientation. Herdr TUI and
  herdr-app cannot re-parent a running pane at a window edge.
- **Resize mode limits**: tmux and Herdr TUI expose resize only inside prefix
  `Z` mode; moving a pane to another tab or window has no direction key and
  stays palette/CLI/prefix-only.
- **IME exclusion**: `Ctrl+Alt+h/j` must remain excluded from fcitx5 hint
  triggers so the input method does not intercept pane swaps.
