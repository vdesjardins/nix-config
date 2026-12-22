# Pane keybindings

One scheme across every tool that has panes. Vim directions: `h` left, `j` down,
`k` up, `l` right.

| Action | Keys | tmux | Rex | Herdr TUI | herdr-app | Ghostty |
| --- | --- | --- | --- | --- | --- | --- |
| Focus pane | `Ctrl+hjkl` | yes | yes | yes | yes | yes |
| Resize (fine / coarse) | `Alt+hjkl` / `Alt+Shift+hjkl` | prefix `Z` mode only | yes | prefix `Z` mode only | yes | yes |
| Move (swap with neighbour) | `Ctrl+Alt+hjkl` | yes | yes (`pane.move.*`) | yes (`swap_pane_*`) | yes (`pane.swap:*`) | no |

## Limits

- **Ghostty** has no split swap or move action (`ghostty +list-actions` offers only
  `new_split`, `goto_split`, `resize_split`, `equalize_splits`, `toggle_split_zoom`).
  Closest workaround: run Rex or tmux inside Ghostty, where the binding works.
- **Moving a pane to another tab or window** has no direction key. Rex offers
  `pane.move_to_tab` (takes a `window_id`, so it is palette/CLI only); Herdr
  offers `herdr pane move` on the CLI only; tmux has `join-pane` (prefix `J`).
- `Ctrl+Alt+h/j` is excluded from fcitx5 hint triggers so it is not stolen.
