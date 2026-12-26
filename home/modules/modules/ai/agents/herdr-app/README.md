# Herdr desktop configuration

The desktop app is separate from the Herdr TUI. Its module owns its defaults;
it does not read the TUI module or generated TOML.

Migrated preferences:

- Tokyo Night theme.
- Ctrl-Space sequences for new spaces, picker, sidebar, tabs, pane navigation,
  renaming, splits, and tab selection (1–9).
- Ctrl-Space Z toggles zoom for the focused pane: fill the available pane area,
  then restore the previous layout while keeping focus on that pane.
- Ctrl-H/J/K/L pane navigation while a terminal is focused, as in the TUI.
- Alt-H/J/K/L pane resizing (matching Ghostty, WezTerm, Rex, and Neovim
  smart-splits), overriding Herdr's default Alt-H/J/K/L focus bindings.
- Ctrl-Space D closes the window, leaving core terminals running.
- Ctrl-Space Shift-S opens the command palette as the closest equivalent to Go To.
- Pane focus-follows-mouse (`hoverFocus.enable`, enabled by default) via a custom
  `hoverfocus` mod and `main-hover` layout (selected by merging `layout` into
  `shared.json`). Because `herdr-app` 0.1.20 has no built-in hover-focus setting,
  this uses the pane's hover-revealed header slot and replaces the default pane
  header bar.

Quick select (`quickSelect.enable`, Ctrl-Space F) is a custom mod because the
app loads no TUI plugins. It shows the focused terminal's visible rows in a
dialog rather than drawing over the pane: mods cannot paint on a terminal.

The desktop app already starts new terminals in the focused terminal's folder.
Configuration reloads on save, so no reload binding is needed.

Not migrated: last-pane history, pane cycling, persistent resize mode, external
scrollback editing, TUI shell mode, onboarding, pane-history experiments, update
channel/check flags, toast suppression/delay, and per-agent Droid sound control.
There are no direct equivalents in the pinned desktop app's documented commands
and settings. Existing desktop alert settings are preserved rather than silencing
all agents. The source-built desktop package does not self-update.

`settings` and `keybindings` are merged into writable JSON files at activation.
Nix-managed fields win; unrelated interactive settings and shortcuts survive.
Original files are saved once as `settings.json.before-nix` and
`keys.json.before-nix`. Removing a field from Nix does not remove its previously
merged value: delete that field from the live JSON to return it to app defaults.
Disabling the module stops managing it but preserves writable user settings.

The TUI configuration and existing terminal sessions are left intact.

## Core startup

The module runs `hc server start` at GUI login on macOS and when the systemd
user manager starts on Linux (at boot if lingering is enabled). Herdr manages
the core's process lifecycle. Neither platform opens the graphical window
automatically. Set `modules.ai.agents.herdr-app.core.startAtLogin = false` to
keep startup on demand.

## dev-mac remote access

The `vince@dev-mac` Home Manager generation installs the pinned Darwin Rex CLI,
Herdr desktop app, and core. Its login agents keep Rex running and start Herdr
core via `hc server start`; Herdr manages the core's process lifecycle. The
Herdr window is not started automatically. Open it from Finder when needed, or
request that macOS open it via SSH. The login agents require a macOS GUI session
and do not run at the FileVault unlock screen or after logout.

From v, with the existing `dev-mac` SSH host and its verified host key:

```sh
rex hosts add dev-mac ssh://dev-mac # once per Rex home
rex hosts check
rex -S dev-mac session ls
ssh dev-mac hc server status
ssh dev-mac herdr-app  # open or raise the window, only when needed
ssh dev-mac herdr-app status
ssh dev-mac herdr-app ls
```

The Rex host entry also lets an SSH-capable Rex GUI open remote sessions. Herdr's
CLI drives the window on the Mac, not a mirrored window on v. To see its current
frame without enabling screen sharing, run `ssh dev-mac herdr-app shot
/tmp/dev-mac-herdr.png`, then copy the image with `scp` and delete it when done.
The frame can contain sensitive terminal output.

**Trust boundary:** Rex uses its owner-only Unix socket (mode `0600`); Herdr
uses its local window IPC. Neither listens on a network port. Only the existing
native OpenSSH service is reachable over the tailnet: `ts-40a` grants
`tag:ai-host` → `tag:dev-mac` TCP 22, and `sshd` also restricts the source
addresses and requires the provisioned public key. Do not add direct Rex/Herdr
ports, Funnel, or broader SSH grants. Treat access as full shell access as
`vince`, including access to terminal input/output and the account's files.
Home Manager does not change the SSH listener or Tailnet policy.
