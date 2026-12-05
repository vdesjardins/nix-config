# Waybar media widget

Enable the optional widget with:

```nix
modules.desktop.extensions.waybar.music.enable = true;
```

Media, volume, and microphone sit together at the start of the right-side group,
before backlight, network, and printer. They share yellow text and background
styling. It shows the player icon,
playback state,
artist and title, truncated to 45 characters. The tooltip has the full metadata
and controls. Paused media stays visible; no player or stopped playback hides it.

The default `music.player = "playerctld"` follows the active MPRIS player across
Spotifyd, Firefox, Spotify, VLC, mpv, and other compatible applications. It needs
no Spotify credentials or Spotifyd integration. The module installs playerctl,
which supplies playerctld's D-Bus activation file. Browser sites must expose media
controls; not every embedded player provides metadata or all playback actions.

Waybar's native MPRIS controls act on the displayed player:

- Left click toggles play/pause.
- Middle click requests the previous track.
- Right click requests the next track.

Only actions supported by the player can take effect. No custom playback script
or periodic metadata polling is used.

To restrict the widget or exclude a player:

```nix
modules.desktop.extensions.waybar.music = {
  enable = true;
  player = "playerctld"; # Use "spotifyd" to follow only Spotifyd.
  ignoredPlayers = ["firefox"]; # Only applies with playerctld.
  maxLength = 30;
};
```

The widget is disabled by default and enabled for `vince@v` in
`home/users/vince-v.nix`. Disabling it removes the module configuration and its
playerctl dependency contribution. Other enabled modules can independently
install playerctl.

`tests/default.nix` is discovered by the flake. It uses isolated Home Manager
fixtures to test defaults, controls configuration, overrides, dependency
ownership, Spotifyd independence, and enable/disable behavior. It also checks
that the widget is enabled in the host configuration.

```sh
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link
```

The implementation follows the pinned Waybar 0.16.0
[MPRIS documentation](https://github.com/Alexays/Waybar/blob/0.16.0/man/waybar-mpris.5.scd).
Configuration tests do not replace checking the displayed widget in a live
Wayland session.
