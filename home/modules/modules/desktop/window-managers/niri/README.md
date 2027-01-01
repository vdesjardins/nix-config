# Niri

The workspace-move binds (`Mod+Shift+<n>`, `Mod+Ctrl+Page_Up/Down` and
`Mod+Ctrl+Shift+Grave`) send the column away and leave focus where it is.

To follow the column instead, override the bind without `focus = false`:

```nix
modules.desktop.window-managers.niri.keybindings."Mod+Shift+1".action =
  lib.mkForce {move-column-to-workspace = "1";};
```

## Notifications

Press **Mod+Ctrl+Space** to dismiss all notifications or **Mod+Ctrl+Grave** to
recall the most recent one; **Mod+Ctrl+N** opens the Quickshell Notification
Center. Without Quickshell, the first two drive Dunst. Hyprland uses Dunst with
Super as Mod. Recalled notifications stay visible until dismissed.
