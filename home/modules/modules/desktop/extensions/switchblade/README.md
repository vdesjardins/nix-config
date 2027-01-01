# Switchblade

Gaps on Niri, from the v0.1.39 source:

- Window snapping and switching do not work. The backends are X11, Hyprland and
  sway; any other Wayland session is reported as unsupported.
- The built-in `Alt+Space` summon hotkey needs a `GlobalShortcuts` portal, which
  Niri's portal backend lacks. Use the module's Niri binding.

Desktop entry actions (such as Firefox's private window) are not listed, on any
compositor. Rofi's drun mode lists them.

Self-update is off for `/nix/store` installs, and "Launch at Login" is
unsupported on Linux: the package version and user service cover both.

`settings` is written through `switchblade config set` before each service start,
because the app rewrites its own config file. Removing a key does not restore the
default: run `switchblade config reset <key>`. A change made in the app lasts
until the next service start. Turning `clipboard.enabled` off stops recording but
keeps the existing history.

To test a daemon in isolation, give it its own `HOME` rather than
`SWITCHBLADE_CONTROL_SOCK`: that override drops daemon mode, and with it the
layer-shell overlay.
