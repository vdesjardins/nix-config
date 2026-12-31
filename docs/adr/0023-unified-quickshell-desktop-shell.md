---
area: desktop
status: accepted
date: 2026-12-30
---

# Unified Niri-only Quickshell desktop shell

We will replace Waybar, Dunst, and the standalone GTK3 `ai-usage-popover.py`
hack with a custom, Niri-only **Quickshell** (`quickshell` + Home Manager
`programs.quickshell`) shell in `home/modules/modules/desktop/extensions/quickshell/`.
Stage 1 (`nix-8z60`) consolidates the status bar and rich native popovers,
on-screen displays (OSDs), and notifications with a Notification Center into a
single process, while keeping `rofi`, `shortcut-overlay`, `cliphist`,
`swaylock-effects`, `swayidle`, `awww`, and `polkit-gnome` standalone until
Stage 2.

## Considered Options

- **Noctalia v5 (`programs.noctalia`)** — dropped Quickshell for a C++/OpenGL
  rewrite with Luau plugins and mutable `~/.local/state/noctalia/settings.toml`;
  awkward fit for cross-module declarative Nix registration and incremental
  migration.
- **Dux Shell (formerly DankMaterialShell)** — dropped Quickshell for a custom
  Qt runtime + Go daemon, requires an extra flake input, and centers on
  Material 3 runtime JSON state.
- **Omarchy 4 (`omarchy-shell`) directly** — Arch/Hyprland-coupled and
  consolidates 8 daemons at once; adopted as an architectural reference rather
  than a dependency.
- **Multi-compositor bar (Niri + Hyprland + Sway)** — adds unused IPC backends;
  `vince@v` daily-drives Niri, so gating `quickshell.service` with
  `ConditionEnvironment=XDG_CURRENT_DESKTOP=niri` keeps Hyprland/Sway on Waybar
  without extra complexity.
- **Bespoke per-widget options on the shell module (Waybar pattern) or runtime
  plugin-directory scanning** — bespoke options couple the shell core to every
  provider module, while runtime folder scanning weakens Nix-level validation.
- **Stylix or hardcoded QML color literals** — Stylix is broader than needed
  today, while hardcoded QML colors would block future live theme switching.

## Consequences

- **Niri IPC ownership:** Quickshell has no built-in Niri service, so the shell
  owns a small `NiriService` singleton over `$NIRI_SOCKET` (`event-stream` for
  workspaces/windows, workspace-ID actions) shared by the bar and future
  window-aware widgets (such as `session-restore` in `nix-iljc`).
- **Declarative widget registration and module independence:** The shell
  declares `modules.desktop.extensions.quickshell.bar.widgets.<id>` (`enable`,
  `section`, `order`, `component` as a built-in name or Nix-store QML path, and
  `settings`), compiled into a Nix-generated manifest JSON. Provider modules
  (`desktop-toggles`, `screen-recorder`, `ai-usage`, `printer`, `wifi`, and
  future plugins) register inside their own `lib.mkIf cfg.enable` and list
  `desktop/extensions/quickshell` in `checks/module-independence-sweep.nix` and
  test `explicitDeps`.
- **Typed IPC replaces signal juggling:** `IpcHandler` targets (`shell`, `osd`,
  `notifications`, `widgets`) replace `pkill -RTMIN+N waybar`, `SIGUSR1` Zen
  toggles, and `dunstctl`. PipeWire volume/mic OSDs trigger reactively inside
  the shell, brightness reactively from udev backlight events (so no
  compositor keybinding has to know about the shell); toggles call
  `qs ipc call osd`. `desktop-toggle`
  prefers `qs ipc call` and falls back to Waybar/Dunst while coexisting or on
  Hyprland.
- **Dynamic-theme-ready tokens:** `Theme.qml` loads semantic color and
  typography tokens (defaulting to Tokyo Night and `mononoki Nerd Font`) via
  `FileView` from a Nix-generated `theme.json`, with an optional writable
  override at `~/.local/state/quickshell-shell/theme.json` and
  `qs ipc call shell reloadTheme` so live theme switching needs no QML refactor.
- **UX contracts:** Bottom island-pill bar on every monitor (`DP-2` vertical,
  `DP-3` horizontal) with per-monitor Niri workspaces, bounded widget widths,
  clicked-monitor popover anchoring, Zen-mode hide, and optional
  clear/glassy/opaque style cycling. MPRIS uses a capped smooth marquee pill
  (left-click rich popover with album art/seek/player-switcher, middle-click
  play/pause, right-click next); `ai-usage` merges its tooltip and GTK3 popover
  into one left-click `PopupWindow` (right-click refreshes) backed by a
  pure-JSON collector; notifications render bottom-right toasts above the bar
  plus a Notification Center bell pill/drawer preserving `Mod+Ctrl+Space` and
  `Mod+Ctrl+Grave`.
- **Safe coexistence and hot-reload loop:** The module stays opt-in until
  cutover (`nix-8z60.7`), exposes `notifications.enable` so Dunst can hold
  `org.freedesktop.Notifications` during prototyping, and supports a
  `qs -p <worktree>` hot-reload loop against the generated manifest and theme
  JSON.
- **Deferred scope:** Live Agents / Beads / Falcon widgets, live theme switcher
  UI/CLI, runtime edge-dragging/reordering, flicker-free restart cover, and
  Stage 2 consolidation (`rofi`, `shortcut-overlay`, `cliphist`, lock/wallpaper/
  polkit) are tracked as separate post-cutover follow-up beads.
