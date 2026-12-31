# Quickshell desktop shell

Opt-in, Niri-only Quickshell prototype that coexists with Waybar, Dunst, and
Rofi. See
[ADR 0023](../../../../../../docs/adr/0023-unified-quickshell-desktop-shell.md)
for the architecture and migration plan.

## Coexistence constraints

- `modules.desktop.extensions.quickshell.enable` defaults to `false`.
- `notifications.enable` defaults to `false` so Dunst keeps owning
  `org.freedesktop.Notifications` while prototyping.
- `quickshell.service` is gated with
  `ConditionEnvironment=XDG_CURRENT_DESKTOP=niri` so Hyprland and Sway stay on
  Waybar.

## Hot-reload development loop

Run the prototype directly from a writable worktree without rebuilding Home
Manager (defaults to `--position top` so it sits cleanly opposite bottom
Waybar):

```sh
quickshell-dev --source "$PWD/home/modules/modules/desktop/extensions/quickshell/shell"
```

Or run `dev-shell.sh` before enabling the module:

```sh
./home/modules/modules/desktop/extensions/quickshell/dev-shell.sh \
  --position top --style glassy
```

Quickshell watches QML files (`settings.watchFiles: true`), `manifest.json`,
and `theme.json` (plus `~/.local/state/quickshell-shell/theme.json` overrides)
for live reloads.

## IPC targets

```sh
qs ipc call shell status
qs ipc call shell cycleStyle
qs ipc call shell toggleZen
qs ipc call shell setZen true
qs ipc call shell reloadTheme
qs ipc call osd display "󰕾" "Volume" 0.65
qs ipc call widgets refresh desktop-toggles
qs ipc call widgets refresh recording
qs ipc call widgets refresh ai-usage
```
