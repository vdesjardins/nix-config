# Quickshell desktop shell

Niri-only Quickshell shell, on by default in the desktop role. See
[ADR 0023](../../../../../../docs/adr/0023-unified-quickshell-desktop-shell.md)
for the architecture.

## Coexistence constraints

- Waybar and Dunst stay installed for Hyprland and Sway. The desktop role keeps
  them off Niri with their `skipDesktops` options; setting
  `quickshell.enable = false` hands Niri back to both.
- Both daemons cannot own `org.freedesktop.Notifications` under Niri, so
  `notifications.enable` requires Dunst to be disabled or to skip `niri`.
- After the first switch to Quickshell, log out and back in: the running session
  may still hold the old notification daemon.
- Notification history lives in memory and is lost when the service restarts,
  which a switch does whenever the shell, manifest or theme changes.
  A hot reload keeps only notifications still open on D-Bus.
- Changing `notifications.enable` needs a restart: a hot reload does not
  release the D-Bus name.
- Bar items act on press, and opening a pop-up closes the Notification Center:
  under Niri the open center holds keyboard focus, which cancels an ordinary
  click and refuses a pop-up grab. Only a real compositor test
  (`tests/bell-click.sh`) catches this.
- Pop-ups close through their xdg grab (`AnchoredPopover`). The Notification
  Center is a layer surface that also opens from a key binding, so it closes
  when it loses keyboard focus instead.
- Closing a toast closes the notification for its sender and keeps a copy for
  recall and the Notification Center. A timed-out toast stays open, so its
  actions still work there.
- A replacement that changes nothing the shell can read does not bring a toast
  back: Quickshell 0.3.2 signals property changes, not replacements.
- Sender images are not shown, only themed app icons: Quickshell 0.3.2 does not
  validate raw image data.
- `quickshell.service` is gated with
  `ConditionEnvironment=XDG_CURRENT_DESKTOP=niri`.

## Hot-reload development loop

Run the prototype directly from a writable worktree without rebuilding Home
Manager (defaults to `--position top` so it sits opposite the installed bar):

```sh
quickshell-dev --source "$PWD/home/modules/modules/desktop/extensions/quickshell/shell"
```

Or run `dev-shell.sh` without the module:

```sh
./home/modules/modules/desktop/extensions/quickshell/dev-shell.sh \
  --position top --style glassy
```

A JavaScript array read through a delegate's `modelData` arrives as a Qt list:
`Array.isArray` is false for it.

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
