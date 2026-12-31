# Quickshell desktop shell

Opt-in, Niri-only Quickshell prototype that coexists with Waybar, Dunst, and
Rofi. See
[ADR 0023](../../../../../../docs/adr/0023-unified-quickshell-desktop-shell.md)
for the architecture and migration plan.

## Coexistence constraints

- `modules.desktop.extensions.quickshell.enable` defaults to `false`.
- `notifications.enable` defaults to `false` so Dunst keeps owning
  `org.freedesktop.Notifications` until cutover. Enabling it requires disabling
  Dunst, which also removes Dunst's Hyprland notification bindings; Quickshell
  provides none for Hyprland.
- Notification history lives in memory and is lost when the service restarts.
  A hot reload keeps only notifications still open on D-Bus.
- Changing `notifications.enable` needs a restart: a hot reload does not
  release the D-Bus name.
- Closing a toast closes the notification for its sender and keeps a copy for
  recall and the Notification Center. A timed-out toast stays open, so its
  actions still work there.
- A replacement that changes nothing the shell can read does not bring a toast
  back: Quickshell 0.3.2 signals property changes, not replacements.
- Sender images are not shown, only themed app icons: Quickshell 0.3.2 does not
  validate raw image data.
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
qs ipc call notifications dnd toggle
qs ipc call notifications toggleCenter
qs ipc call notifications dismissAll
qs ipc call notifications recall
qs ipc call notifications clear
qs ipc call notifications dump
qs ipc call widgets refresh desktop-toggles
qs ipc call widgets refresh recording
qs ipc call widgets refresh ai-usage
```
