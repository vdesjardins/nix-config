{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe getExe' mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) attrs attrsOf bool listOf nullOr str submodule;

  cfg = config.modules.desktop.window-managers.niri;

  keybindingType = submodule {
    options = {
      title = mkOption {
        type = nullOr str;
        default = null;
        description = "Human-readable title shown in the hotkey overlay.";
      };
      category = mkOption {
        type = str;
        default = "Other";
        description = "Logical section/category for grouping shortcuts.";
      };
      keywords = mkOption {
        type = listOf str;
        default = [];
        description = "Additional search keywords or aliases for the shortcut.";
      };
      hidden = mkOption {
        type = bool;
        default = false;
        description = "Whether to hide this shortcut from the hotkey overlay.";
      };
      executable = mkOption {
        type = bool;
        default = true;
        description = "Whether this shortcut can be executed when selected in the shortcut overlay.";
      };
      props = mkOption {
        type = attrs;
        default = {};
        description = "Additional Niri bind KDL properties (e.g. allow-when-locked, repeat).";
      };
      action = mkOption {
        type = attrs;
        description = "Niri bind action attribute set (e.g. { spawn = [ \"ghostty\" ]; }).";
      };
    };
  };

  compileBind = _key: bind: let
    titleProps =
      if bind.hidden
      then {hotkey-overlay-title = null;}
      else lib.optionalAttrs (bind.title != null) {hotkey-overlay-title = bind.title;};
    mergedProps = bind.props // titleProps;
  in
    lib.optionalAttrs (mergedProps != {}) {_props = mergedProps;} // bind.action;

  # Move without following the window to its new workspace.
  inBackground = workspace: {
    _args = [workspace];
    _props.focus = false;
  };

  terminal = "ghostty";
  fileManager = "ghostty --class=org.my.yazi -e yazi";
  browser = "firefox";
  passwordManager = "bitwarden-desktop";
  lockScreen = "${config.home.profileDirectory}/bin/lock-screen";

  niri-quake-terminal = pkgs.writeShellScript "niri-quake-terminal" ''
    set -euo pipefail
    niri_bin="${getExe pkgs.niri}"
    jq_bin="${getExe pkgs.jq}"

    win_json=$("$niri_bin" msg -j windows | "$jq_bin" -c 'first(.[] | select(.app_id == "org.my.quake")) // empty')

    # Floating sizes are fixed pixels once mapped. Re-apply the window-rule
    # proportions (keep in sync with the org.my.quake rule) for the given
    # output and center horizontally at the top like default-floating-position.
    # Output the terminal was last sized for. The hidden scratchpad workspace
    # can live on any output, so comparing outputs at summon time is not enough.
    state_file="''${XDG_RUNTIME_DIR:-/tmp}/niri-quake-output"

    fit_to_output() {
      local id=$1 output=$2 out_width want got cur_output attempt
      out_width=$("$niri_bin" msg -j outputs | "$jq_bin" -er --arg o "$output" '.[$o].logical.width')
      want=$((out_width * 8 / 10))
      # A new window can map on another output or be resized again by the
      # client right after mapping, so verify and retry briefly.
      for attempt in 1 2 3 4 5 6 7 8 9 10; do
        cur_output=$("$niri_bin" msg -j windows | "$jq_bin" -r --argjson id "$id" --argjson ws "$("$niri_bin" msg -j workspaces)" \
          '.[] | select(.id == $id).workspace_id as $w | $ws[] | select(.id == $w).output')
        if [[ -n "$cur_output" && "$cur_output" != "$output" ]]; then
          "$niri_bin" msg action move-window-to-monitor --id "$id" "$output"
        fi
        "$niri_bin" msg action set-window-width --id "$id" "80%"
        "$niri_bin" msg action set-window-height --id "$id" "45%"
        "$niri_bin" msg action move-floating-window --id "$id" -x "$((out_width / 10))" -y 20
        sleep 0.2
        got=$("$niri_bin" msg -j windows | "$jq_bin" -r --argjson id "$id" '.[] | select(.id == $id).layout.window_size[0]')
        if [[ "$got" -ge $((want - 2)) && "$got" -le $((want + 2)) ]]; then
          break
        fi
      done
      printf '%s' "$output" > "$state_file"
    }

    if [[ -z "$win_json" ]]; then
      # The open-time rule can size the new window against the wrong output,
      # so wait for it to map and fit it to the focused output explicitly.
      spawn_output=$("$niri_bin" msg -j workspaces | "$jq_bin" -er 'first(.[] | select(.is_focused)).output')
      ${terminal} --class=org.my.quake &
      for _ in $(seq 50); do
        new_id=$("$niri_bin" msg -j windows | "$jq_bin" -r 'first(.[] | select(.app_id == "org.my.quake")).id // empty')
        [[ -n "$new_id" ]] && break
        sleep 0.1
      done
      if [[ -n "$new_id" ]]; then
        fit_to_output "$new_id" "$spawn_output"
      fi
      exit 0
    fi

    win_id=$(printf '%s' "$win_json" | "$jq_bin" -r '.id')
    win_ws_id=$(printf '%s' "$win_json" | "$jq_bin" -r '.workspace_id')

    workspaces=$("$niri_bin" msg -j workspaces)
    focused_ws=$("$jq_bin" -ce 'first(.[] | select(.is_focused))' <<< "$workspaces")
    focused_output=$("$jq_bin" -er '.output' <<< "$focused_ws")
    win_output=$("$jq_bin" -er --argjson id "$win_ws_id" '.[] | select(.id == $id).output' <<< "$workspaces")
    focused_ws_id=$(printf '%s' "$focused_ws" | "$jq_bin" -r '.id')
    focused_ws_idx=$(printf '%s' "$focused_ws" | "$jq_bin" -r '.idx')

    if [[ "$win_ws_id" == "$focused_ws_id" ]]; then
      "$niri_bin" msg action move-window-to-workspace --window-id "$win_id" --focus false scratchpad
    else
      # Workspace indices are local to the window's output. Moving to a
      # different output directly lands on that output's active workspace.
      if [[ "$win_output" != "$focused_output" ]]; then
        "$niri_bin" msg action move-window-to-monitor --id "$win_id" "$focused_output"
        fit_to_output "$win_id" "$focused_output"
      else
        "$niri_bin" msg action move-window-to-workspace --window-id "$win_id" --focus false "$focused_ws_idx"
        if [[ "$(cat "$state_file" 2>/dev/null || true)" != "$focused_output" ]]; then
          fit_to_output "$win_id" "$focused_output"
        fi
      fi
      "$niri_bin" msg action focus-window --id "$win_id"
    fi
  '';

  niri-focus-default-workspace = pkgs.writeShellApplication {
    name = "niri-focus-default-workspace";
    runtimeInputs = [pkgs.niri pkgs.jq];
    text = builtins.readFile ./focus-default-workspace.sh;
  };

  niri-toggle-scratchpad = pkgs.writeShellScript "niri-toggle-scratchpad" ''
    niri_bin="${getExe pkgs.niri}"
    jq_bin="${getExe pkgs.jq}"

    focused_ws_name=$("$niri_bin" msg -j workspaces | "$jq_bin" -r 'first(.[] | select(.is_focused == true) | .name) // empty')

    if [[ "$focused_ws_name" == "scratchpad" ]]; then
      "$niri_bin" msg action focus-workspace-previous
    else
      "$niri_bin" msg action focus-workspace scratchpad
    fi
  '';
in {
  options.modules.desktop.window-managers.niri = {
    enable = mkEnableOption "niri wm";

    wallpapersPath = mkOption {
      type = str;
    };

    keybindings = mkOption {
      type = attrsOf keybindingType;
      default = {};
      description = "Declarative Niri keybindings registry compiled into wayland.windowManager.niri.settings.binds.";
    };
  };

  config = mkIf cfg.enable {
    programs.zsh.shellGlobalAliases.CL = "wl-copy";

    home.packages = with pkgs; [
      alsa-utils
      arandr
      brightnessctl
      clipse
      grim
      jq
      papirus-icon-theme
      playerctl
      pulseaudio
      slurp
      swaybg
      wev
      wl-clipboard
      wlr-randr
      wshowkeys
      wtype
      xdg-utils
      ydotool
    ];

    services = {
      awww.enable = true;
      polkit-gnome.enable = true;
    };

    systemd.user.services = {
      polkit-gnome.Unit.ConditionEnvironment = lib.mkForce [
        "WAYLAND_DISPLAY"
        "XDG_CURRENT_DESKTOP=niri"
      ];
    };

    modules.desktop.window-managers.niri.keybindings = {
      "Mod+H" = {
        title = "Focus Left";
        category = "Navigation";
        action.focus-column-or-monitor-left = {};
      };
      "Mod+J" = {
        title = "Focus Down";
        category = "Navigation";
        action.focus-window-or-monitor-down = {};
      };
      "Mod+K" = {
        title = "Focus Up";
        category = "Navigation";
        action.focus-window-or-monitor-up = {};
      };
      "Mod+L" = {
        title = "Focus Right";
        category = "Navigation";
        action.focus-column-or-monitor-right = {};
      };

      "Mod+Shift+H" = {
        title = "Move Column Left";
        category = "Navigation";
        action.move-column-left-or-to-monitor-left = {};
      };
      "Mod+Shift+J" = {
        title = "Move Window Down";
        category = "Navigation";
        action.move-window-down = {};
      };
      "Mod+Shift+K" = {
        title = "Move Window Up";
        category = "Navigation";
        action.move-window-up = {};
      };
      "Mod+Shift+L" = {
        title = "Move Column Right";
        category = "Navigation";
        action.move-column-right-or-to-monitor-right = {};
      };

      "Mod+Home" = {
        title = "Focus First Column";
        category = "Navigation";
        keywords = ["first" "start" "column"];
        action.focus-column-first = {};
      };
      "Mod+End" = {
        title = "Focus Last Column";
        category = "Navigation";
        keywords = ["last" "end" "column"];
        action.focus-column-last = {};
      };
      "Mod+Ctrl+Home" = {
        title = "Move Column to First";
        category = "Navigation";
        keywords = ["move" "first" "start" "column"];
        action.move-column-to-first = {};
      };
      "Mod+Ctrl+End" = {
        title = "Move Column to Last";
        category = "Navigation";
        keywords = ["move" "last" "end" "column"];
        action.move-column-to-last = {};
      };

      "Mod+Ctrl+H" = {
        title = "Focus Monitor Left";
        category = "Navigation";
        keywords = ["monitor" "output" "screen" "left"];
        action.focus-monitor-left = {};
      };
      "Mod+Ctrl+J" = {
        title = "Focus Monitor Down";
        category = "Navigation";
        keywords = ["monitor" "output" "screen" "down"];
        action.focus-monitor-down = {};
      };
      "Mod+Ctrl+K" = {
        title = "Focus Monitor Up";
        category = "Navigation";
        keywords = ["monitor" "output" "screen" "up"];
        action.focus-monitor-up = {};
      };
      "Mod+Ctrl+L" = {
        title = "Focus Monitor Right";
        category = "Navigation";
        keywords = ["monitor" "output" "screen" "right"];
        action.focus-monitor-right = {};
      };

      "Mod+Ctrl+Shift+H" = {
        title = "Move Column to Monitor Left";
        category = "Navigation";
        keywords = ["move" "monitor" "output" "left"];
        action.move-column-to-monitor-left = {};
      };
      "Mod+Ctrl+Shift+J" = {
        title = "Move Column to Monitor Down";
        category = "Navigation";
        keywords = ["move" "monitor" "output" "down"];
        action.move-column-to-monitor-down = {};
      };
      "Mod+Ctrl+Shift+K" = {
        title = "Move Column to Monitor Up";
        category = "Navigation";
        keywords = ["move" "monitor" "output" "up"];
        action.move-column-to-monitor-up = {};
      };
      "Mod+Ctrl+Shift+L" = {
        title = "Move Column to Monitor Right";
        category = "Navigation";
        keywords = ["move" "monitor" "output" "right"];
        action.move-column-to-monitor-right = {};
      };

      "Mod+BracketLeft" = {
        title = "Consume or Expel Window Left";
        category = "Windows & Layout";
        action.consume-or-expel-window-left = {};
      };
      "Mod+BracketRight" = {
        title = "Consume or Expel Window Right";
        category = "Windows & Layout";
        action.consume-or-expel-window-right = {};
      };
      "Mod+Comma" = {
        title = "Stack Right Window in Column";
        category = "Windows & Layout";
        action.consume-window-into-column = {};
      };
      "Mod+Period" = {
        title = "Expel Bottom Window from Column";
        category = "Windows & Layout";
        action.expel-window-from-column = {};
      };

      "Mod+1" = {
        title = "Focus Workspace 1";
        category = "Workspaces";
        action.focus-workspace = "1";
      };
      "Mod+2" = {
        title = "Focus Workspace 2";
        category = "Workspaces";
        action.focus-workspace = "2";
      };
      "Mod+3" = {
        title = "Focus Workspace 3";
        category = "Workspaces";
        action.focus-workspace = "3";
      };
      "Mod+4" = {
        title = "Focus Workspace 4";
        category = "Workspaces";
        action.focus-workspace = "4";
      };
      "Mod+5" = {
        title = "Focus Workspace 5";
        category = "Workspaces";
        action.focus-workspace = "5";
      };
      "Mod+6" = {
        title = "Focus Workspace 6";
        category = "Workspaces";
        action.focus-workspace = "6";
      };
      "Mod+7" = {
        title = "Focus Workspace 7";
        category = "Workspaces";
        action.focus-workspace = "7";
      };
      "Mod+8" = {
        title = "Focus Workspace 8";
        category = "Workspaces";
        action.focus-workspace = "8";
      };
      "Mod+9" = {
        title = "Focus Workspace 9";
        category = "Workspaces";
        action.focus-workspace = "9";
      };
      "Mod+0" = {
        title = "Focus Workspace 10";
        category = "Workspaces";
        action.focus-workspace = "10";
      };

      "Mod+Shift+1" = {
        title = "Move Column to Workspace 1";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "1";
      };
      "Mod+Shift+2" = {
        title = "Move Column to Workspace 2";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "2";
      };
      "Mod+Shift+3" = {
        title = "Move Column to Workspace 3";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "3";
      };
      "Mod+Shift+4" = {
        title = "Move Column to Workspace 4";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "4";
      };
      "Mod+Shift+5" = {
        title = "Move Column to Workspace 5";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "5";
      };
      "Mod+Shift+6" = {
        title = "Move Column to Workspace 6";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "6";
      };
      "Mod+Shift+7" = {
        title = "Move Column to Workspace 7";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "7";
      };
      "Mod+Shift+8" = {
        title = "Move Column to Workspace 8";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "8";
      };
      "Mod+Shift+9" = {
        title = "Move Column to Workspace 9";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "9";
      };
      "Mod+Shift+0" = {
        title = "Move Column to Workspace 10";
        category = "Workspaces";
        action.move-column-to-workspace = inBackground "10";
      };
      "Mod+Tab" = {
        title = "Focus Previous Workspace";
        category = "Workspaces";
        keywords = ["previous" "back" "last" "workspace"];
        action.focus-workspace-previous = {};
      };
      "Mod+Page_Down" = {
        title = "Focus Workspace Down";
        category = "Workspaces";
        keywords = ["next" "down" "workspace"];
        action.focus-workspace-down = {};
      };
      "Mod+Page_Up" = {
        title = "Focus Workspace Up";
        category = "Workspaces";
        keywords = ["previous" "up" "workspace"];
        action.focus-workspace-up = {};
      };
      "Mod+Ctrl+Page_Down" = {
        title = "Move Column to Workspace Down";
        category = "Workspaces";
        keywords = ["move" "next" "down" "workspace"];
        action.move-column-to-workspace-down._props.focus = false;
      };
      "Mod+Ctrl+Page_Up" = {
        title = "Move Column to Workspace Up";
        category = "Workspaces";
        keywords = ["move" "previous" "up" "workspace"];
        action.move-column-to-workspace-up._props.focus = false;
      };

      "Mod+Return" = {
        title = "Open Terminal";
        category = "Applications";
        keywords = ["ghostty" "shell" "term"];
        action.spawn = [terminal];
      };
      "Mod+Grave" = {
        title = "Toggle Quake Terminal";
        category = "Scratchpad";
        keywords = ["dropdown" "terminal" "ghostty"];
        action.spawn = ["${niri-quake-terminal}"];
      };
      "Mod+Shift+Grave" = {
        title = "Toggle Scratchpad";
        category = "Scratchpad";
        action.spawn = ["${niri-toggle-scratchpad}"];
      };
      "Mod+Ctrl+Shift+Grave" = {
        title = "Move Column to Scratchpad";
        category = "Scratchpad";
        action.move-column-to-workspace = inBackground "scratchpad";
      };
      "Mod+Shift+F" = {
        title = "Open File Manager";
        category = "Applications";
        keywords = ["files" "yazi"];
        action.spawn-sh = fileManager;
      };
      "Mod+B" = {
        title = "Open Browser";
        category = "Applications";
        keywords = ["web" "firefox"];
        action.spawn = [browser];
      };
      "Mod+M" = {
        title = "Open Gmail";
        category = "Applications";
        keywords = ["email" "mail"];
        action.spawn = [browser "--new-window" "gmail.com"];
      };
      "Mod+N" = {
        title = "Open Neovim";
        category = "Applications";
        keywords = ["editor" "vim" "nvim"];
        action.spawn = [terminal "-e" "nvim"];
      };
      "Mod+T" = {
        title = "Open System Monitor";
        category = "Applications";
        keywords = ["btop" "top" "cpu" "memory"];
        action.spawn = [terminal "-e" "btop"];
      };
      "Mod+Shift+D" = {
        title = "Open Lazydocker";
        category = "Applications";
        keywords = ["docker" "containers"];
        action.spawn = [terminal "-e" "lazydocker"];
      };
      "Mod+G" = {
        title = "Open Signal";
        category = "Applications";
        keywords = ["chat" "messaging"];
        action.spawn = ["signal-desktop"];
      };
      "Mod+O" = {
        title = "Open Logseq";
        category = "Applications";
        keywords = ["notes" "knowledge"];
        action.spawn = ["logseq"];
      };
      "Mod+Shift+V" = {
        title = "Open Password Manager";
        category = "Applications";
        keywords = ["bitwarden" "vault" "secrets"];
        action.spawn = [passwordManager];
      };
      "Mod+E" = {
        title = "Open Calendar";
        category = "Applications";
        keywords = ["schedule" "google"];
        action.spawn = [browser "--new-window" "calendar.google.com"];
      };

      "Mod+V" = {
        title = "Toggle Floating Window";
        category = "Windows & Layout";
        keywords = ["float" "tile"];
        action.toggle-window-floating = {};
      };
      "Mod+Ctrl+V" = {
        title = "Switch Focus Between Floating and Tiling";
        category = "Windows & Layout";
        keywords = ["float" "tile" "focus"];
        action.switch-focus-between-floating-and-tiling = {};
      };
      "Mod+F" = {
        title = "Toggle Fullscreen";
        category = "Windows & Layout";
        keywords = ["fullscreen" "maximize"];
        action.fullscreen-window = {};
      };
      "Mod+Shift+M" = {
        title = "Maximize Column";
        category = "Windows & Layout";
        keywords = ["maximize" "column" "width"];
        action.maximize-column = {};
      };
      "Mod+Ctrl+F" = {
        title = "Expand Column to Available Width";
        category = "Windows & Layout";
        keywords = ["expand" "fill" "width" "column"];
        action.expand-column-to-available-width = {};
      };
      "Mod+C" = {
        title = "Center Column";
        category = "Windows & Layout";
        keywords = ["center" "column" "align"];
        action.center-column = {};
      };
      "Mod+Z" = {
        title = "Zoom or Restore Column Stack";
        category = "Windows & Layout";
        keywords = ["tabbed" "stack"];
        action.toggle-column-tabbed-display = {};
      };
      "Mod+Shift+Q" = {
        title = "Close Window";
        category = "Windows & Layout";
        keywords = ["kill" "quit"];
        action.close-window = {};
      };
      "Mod+R" = {
        title = "Cycle Column Width";
        category = "Windows & Layout";
        keywords = ["resize" "preset"];
        action.switch-preset-column-width = {};
      };
      "Mod+Shift+R" = {
        title = "Cycle Window Height";
        category = "Windows & Layout";
        keywords = ["resize" "preset" "height"];
        action.switch-preset-window-height = {};
      };
      "Mod+Ctrl+R" = {
        title = "Reset Window Height";
        category = "Windows & Layout";
        keywords = ["resize" "reset" "height"];
        action.reset-window-height = {};
      };
      "Mod+Alt+H" = {
        title = "Decrease Column Width";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-column-width = "-10";
      };
      "Mod+Alt+Shift+H" = {
        title = "Decrease Column Width (Coarse)";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-column-width = "-50";
      };
      "Mod+Alt+L" = {
        title = "Increase Column Width";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-column-width = "+10";
      };
      "Mod+Alt+Shift+L" = {
        title = "Increase Column Width (Coarse)";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-column-width = "+50";
      };
      "Mod+Alt+J" = {
        title = "Increase Window Height";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-window-height = "+10";
      };
      "Mod+Alt+Shift+J" = {
        title = "Increase Window Height (Coarse)";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-window-height = "+50";
      };
      "Mod+Alt+K" = {
        title = "Decrease Window Height";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-window-height = "-10";
      };
      "Mod+Alt+Shift+K" = {
        title = "Decrease Window Height (Coarse)";
        category = "Windows & Layout";
        keywords = ["resize"];
        action.set-window-height = "-50";
      };

      "Mod+Shift+X" = {
        title = "Lock Screen";
        category = "System & Overlays";
        keywords = ["lock" "screen"];
        action.spawn = [lockScreen];
      };
      "Mod+Shift+Slash" = {
        title = "Show Shortcuts";
        category = "System & Overlays";
        keywords = ["help" "hotkeys" "keybindings" "overlay"];
        action.show-hotkey-overlay = {};
      };
      "Mod+Shift+Space" = {
        title = "Show Overview";
        category = "System & Overlays";
        keywords = ["workspaces" "expose"];
        action.toggle-overview = {};
      };
      "Mod+Shift+E" = {
        title = "Quit Niri";
        category = "System & Overlays";
        keywords = ["quit" "exit" "logout" "session"];
        action.quit = {};
      };
      "Mod+Shift+P" = {
        title = "Power Off Monitors";
        category = "System & Overlays";
        keywords = ["dpms" "screen" "display" "sleep" "off"];
        action.power-off-monitors = {};
      };
      "Mod+Escape" = {
        title = "Toggle Keyboard Shortcuts Inhibit";
        category = "System & Overlays";
        keywords = ["inhibit" "passthrough" "vm" "remote"];
        props.allow-inhibiting = false;
        action.toggle-keyboard-shortcuts-inhibit = {};
      };

      "Print" = {
        title = "Screenshot Selection";
        category = "Screenshots & Capture";
        keywords = ["capture" "region" "snip"];
        action.screenshot = {};
      };
      "Shift+Print" = {
        title = "Screenshot Window";
        category = "Screenshots & Capture";
        keywords = ["capture"];
        action.screenshot-window = {};
      };
      "Ctrl+Print" = {
        title = "Screenshot Screen";
        category = "Screenshots & Capture";
        keywords = ["capture" "monitor"];
        action.screenshot-screen = {};
      };

      "Mod+Shift+C" = lib.mkDefault {
        title = "Clipboard History";
        category = "System & Overlays";
        keywords = ["cliphist" "paste" "copy"];
        action.spawn-sh = let
          rofiBin =
            if config.programs.rofi.enable
            then config.programs.rofi.finalPackage
            else pkgs.rofi;
        in "${pkgs.cliphist}/bin/cliphist list | ${rofiBin}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | ${pkgs.wl-clipboard}/bin/wl-copy";
      };

      "XF86AudioRaiseVolume" = {
        title = "Raise Volume";
        category = "Media & Hardware";
        keywords = ["audio" "sound" "volume"];
        props.allow-when-locked = true;
        action.spawn = [(getExe' pkgs.wireplumber "wpctl") "set-volume" "-l" "1" "@DEFAULT_AUDIO_SINK@" "5%+"];
      };
      "XF86AudioLowerVolume" = {
        title = "Lower Volume";
        category = "Media & Hardware";
        keywords = ["audio" "sound" "volume"];
        props.allow-when-locked = true;
        action.spawn = [(getExe' pkgs.wireplumber "wpctl") "set-volume" "@DEFAULT_AUDIO_SINK@" "5%-"];
      };
      "XF86AudioMute" = {
        title = "Mute Audio";
        category = "Media & Hardware";
        keywords = ["audio" "sound" "volume"];
        props.allow-when-locked = true;
        action.spawn = [(getExe' pkgs.wireplumber "wpctl") "set-mute" "@DEFAULT_AUDIO_SINK@" "toggle"];
      };
      "XF86AudioMicMute" = {
        title = "Mute Microphone";
        category = "Media & Hardware";
        keywords = ["mic" "audio"];
        props.allow-when-locked = true;
        action.spawn = [(getExe' pkgs.wireplumber "wpctl") "set-mute" "@DEFAULT_AUDIO_SOURCE@" "toggle"];
      };
      "XF86MonBrightnessUp" = {
        title = "Increase Brightness";
        category = "Media & Hardware";
        keywords = ["backlight" "display" "screen"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.brightnessctl) "-e4" "-n2" "set" "5%+"];
      };
      "XF86MonBrightnessDown" = {
        title = "Decrease Brightness";
        category = "Media & Hardware";
        keywords = ["backlight" "display" "screen"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.brightnessctl) "-e4" "-n2" "set" "5%-"];
      };
      "XF86AudioPlay" = {
        title = "Play / Pause Media";
        category = "Media & Hardware";
        keywords = ["media" "music" "play" "pause" "playerctl"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.playerctl) "play-pause"];
      };
      "XF86AudioPause" = {
        title = "Pause Media";
        category = "Media & Hardware";
        keywords = ["media" "music" "pause" "playerctl"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.playerctl) "pause"];
      };
      "XF86AudioNext" = {
        title = "Next Track";
        category = "Media & Hardware";
        keywords = ["media" "music" "next" "skip" "playerctl"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.playerctl) "next"];
      };
      "XF86AudioPrev" = {
        title = "Previous Track";
        category = "Media & Hardware";
        keywords = ["media" "music" "previous" "back" "playerctl"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.playerctl) "previous"];
      };
      "XF86AudioStop" = {
        title = "Stop Media";
        category = "Media & Hardware";
        keywords = ["media" "music" "stop" "playerctl"];
        props.allow-when-locked = true;
        action.spawn = [(getExe pkgs.playerctl) "stop"];
      };
    };

    wayland.windowManager.niri = {
      enable = true;

      settings = {
        prefer-no-csd = {};
        screenshot-path = "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png";

        input = {
          keyboard = {
            xkb = {
              layout = "us";
              variant = "altgr-intl";
              options = "caps:ctrl_modifier";
              model = "pc104";
            };
            repeat-delay = 200;
            repeat-rate = 35;
          };

          mouse = {
            accel-profile = "adaptive";
            natural-scroll = {};
          };

          touchpad = {
            tap = {};
            accel-profile = "adaptive";
            middle-emulation = {};
            natural-scroll = {};
            scroll-factor = 2.0;
          };

          focus-follows-mouse._props.max-scroll-amount = "0%";
        };

        layout = {
          gaps = 10;
          center-focused-column = "never";
          always-center-single-column = {};

          preset-column-widths._children = [
            {proportion = 0.33333;}
            {proportion = 0.5;}
            {proportion = 0.66667;}
            {proportion = 0.95;}
          ];

          default-column-width.proportion = 0.95;

          focus-ring = {
            width = 4;
            active-color = "#7aa2f7";
            inactive-color = "#24283b";
          };

          border.off = {};
        };

        hotkey-overlay = {
          skip-at-startup = {};
          hide-not-bound = {};
        };

        binds = lib.mapAttrs compileBind cfg.keybindings;
      };

      extraConfig = ''
        output "DP-2" {
            mode "3840x2160"
            position x=0 y=0
            scale 1
            transform "90"
        }

        output "DP-3" {
            mode "3840x2160"
            position x=2160 y=529
            scale 1
        }

        workspace "1" { open-on-output "DP-3"; }
        workspace "2" { open-on-output "DP-3"; }
        workspace "3" { open-on-output "DP-3"; }
        workspace "4" { open-on-output "DP-3"; }
        workspace "5" { open-on-output "DP-3"; }
        workspace "6" { open-on-output "DP-3"; }
        workspace "7" { open-on-output "DP-2"; }
        workspace "8" { open-on-output "DP-2"; }
        workspace "9" { open-on-output "DP-2"; }
        workspace "10" { open-on-output "DP-2"; }
        workspace "scratchpad"

        spawn-at-startup "${getExe niri-focus-default-workspace}" "DP-2" "10"

        spawn-at-startup "${getExe pkgs.wl-clip-persist}" "--clipboard" "regular"
        spawn-at-startup "${getExe pkgs.clipse}" "-listen"
        spawn-sh-at-startup "${getExe pkgs.awww} img $(${pkgs.findutils}/bin/find -L ${cfg.wallpapersPath} -maxdepth 1 -type f | ${pkgs.coreutils}/bin/shuf -n 1)"

        window-rule {
            match app-id="^xdg-desktop-portal-gtk$"
            open-floating true
        }

        window-rule {
            match title="^OpenSSH Authentication Passphrase request$"
            open-floating true
            default-column-width { fixed 520; }
        }

        window-rule {
            match app-id="^org\\.twosheds\\.iwgtk$"
            open-floating true
        }

        window-rule {
            match app-id="^([Bb]lueman-manager|[Bb]lueman-adapters|org\\.blueman\\.(Manager|Adapters))$"
            open-floating true
            default-column-width { fixed 800; }
            default-window-height { fixed 600; }
        }

        window-rule {
            match app-id="^com\\.saivert\\.pwvucontrol$"
            open-floating true
            default-column-width { fixed 800; }
            default-window-height { fixed 600; }
        }

        window-rule {
            match app-id="^org\\.my\\.yazi$"
            open-floating true
            default-column-width { proportion 0.7; }
            default-window-height { proportion 0.7; }
        }

        window-rule {
            match app-id="^org\\.my\\.quake$"
            open-floating true
            default-column-width { proportion 0.8; }
            default-window-height { proportion 0.45; }
            default-floating-position x=0 y=20 relative-to="top"
        }

        window-rule {
            match app-id="^org\\.my\\.btop$"
            open-floating true
            default-column-width { proportion 0.9; }
            default-window-height { proportion 0.9; }
        }

        window-rule {
            match app-id="^org\\.my\\.tokscale$"
            open-floating true
            default-column-width { proportion 0.9; }
            default-window-height { proportion 0.9; }
        }

        window-rule {
            match app-id="^[Tt]hunar$"
            open-floating true
            default-column-width { proportion 0.9; }
            default-window-height { proportion 0.9; }
        }
      '';
    };
  };
}
