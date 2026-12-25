# Niri

The workspace-move binds (`Mod+Shift+<n>`, `Mod+Ctrl+Page_Up/Down` and
`Mod+Ctrl+Shift+Grave`) send the column away and leave focus where it is.

To follow the column instead, override the bind without `focus = false`:

```nix
modules.desktop.window-managers.niri.keybindings."Mod+Shift+1".action =
  lib.mkForce {move-column-to-workspace = "1";};
```
