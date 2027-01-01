# Switchblade

Gaps on Niri, from the v0.1.39 source:

- Window snapping and switching do not work. The backends are X11, Hyprland and
  sway; any other Wayland session is reported as unsupported.
- The built-in `Alt+Space` summon hotkey needs a `GlobalShortcuts` portal, which
  Niri's portal backend lacks. Use the module's Niri binding.

Self-update is off for `/nix/store` installs, and "Launch at Login" is
unsupported on Linux: the package version and user service cover both.
