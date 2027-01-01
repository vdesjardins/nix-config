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

Calculator and emoji gaps against the rofi entries, from v0.1.39:

- Return on an emoji pastes with `Ctrl+V` on Niri, because the focused app is
  unknown there. Terminals that need `Ctrl+Shift+V` get nothing: press `Ctrl+C`
  to copy and paste by hand.
- One global skin tone (`emoji_skin_tone` setting), with no per-pick choice.
- No arithmetic on quantities (`100 km / 2 h`, `5 m/s * 10 s`), area or energy
  conversion, or data-rate division. An unanswered query offers file and web
  search instead, so Return can send the expression to a search engine.
