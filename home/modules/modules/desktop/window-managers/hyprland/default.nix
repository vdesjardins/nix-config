{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkOption mkIf getExe;
  inherit (lib.types) attrs attrsOf bool listOf nullOr str submodule;

  cfg = config.modules.desktop.window-managers.hyprland;

  keybindingType = submodule {
    options = {
      title = mkOption {
        type = nullOr str;
        default = null;
        description = "Human-readable title shown in the shortcut overlay.";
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
        description = "Whether to hide this shortcut from the shortcut overlay.";
      };
      executable = mkOption {
        type = bool;
        default = true;
        description = "Whether this shortcut can be executed when selected in the shortcut overlay.";
      };
      key = mkOption {
        type = nullOr str;
        default = null;
        description = "Optional Hyprland key combination override (defaults to the attribute name).";
      };
      opts = mkOption {
        type = attrs;
        default = {};
        description = "Additional Hyprland Lua bind options (e.g. locked, repeating, mouse, release).";
      };
      action = mkOption {
        type = nullOr str;
        default = null;
        description = "Hyprland Lua dispatcher expression (e.g. hl.dsp.focus({ direction = \"left\" })).";
      };
      exec = mkOption {
        type = nullOr str;
        default = null;
        description = "Shell command string compiled into hl.dsp.exec_cmd(...).";
      };
    };
  };

  compileBind = name: bind: let
    key =
      if bind.key != null
      then bind.key
      else name;
    luaAction =
      if bind.exec != null
      then "hl.dsp.exec_cmd(${lib.generators.toLua {} bind.exec})"
      else if bind.action != null
      then bind.action
      else throw "modules.desktop.window-managers.hyprland.keybindings.\"${name}\" must set either `exec` or `action`.";
  in {
    _args =
      [
        key
        (lib.generators.mkLuaInline luaAction)
      ]
      ++ lib.optional (bind.opts != {}) bind.opts;
  };

  hyprland-help-keybinds = pkgs.writeShellScriptBin "hyprland-help-keybinds" ''
    mapfile -t BINDINGS < <(hyprctl binds -j | jq -r '
      def modstr:
        (if (.modmask / 64 | floor) >= 1 then "SUPER + " else "" end) +
        (if ((.modmask % 64) / 8 | floor) >= 1 then "ALT + " else "" end) +
        (if ((.modmask % 8) / 4 | floor) >= 1 then "CTRL + " else "" end) +
        (if (.modmask % 4) >= 1 then "SHIFT + " else "" end)
      ;
      def shorten: if startswith("/nix/store/") then (. | split("/") | last) else . end;
      .[] |
        ((modstr + .key) | . + (" " * (25 - length))) as $key |
        ((.dispatcher + (if .arg and (.arg | length > 0) then " " + (.arg | shorten) else "" end)) | . + (" " * (30 - length))) as $desc |
        "<b>\($key)</b>  <i>\($desc)</i> <span color=\"gray\">\(.dispatcher)\(if .arg and (.arg | length > 0) then " \(.arg)" else "" end)</span>"
    ')

      CHOICE=$(printf '%s\n' "''${BINDINGS[@]}" | rofi -dmenu -i -markup-rows -p "Hyprland Keybinds:")

      CMD=$(echo "$CHOICE" | sed -n 's/.*<span color="gray">\(.*\)<\/span>.*/\1/p')
      EXEC=$(echo "$CHOICE" | sed -n 's/.*<i>\(.*\)<\/i>.*/\1/p')

      if [[ $CMD == exec* ]]; then
          eval "$EXEC"
      else
          hyprctl dispatch "$CMD"
      fi
  '';

  compositor-dpms = pkgs.writeShellScript "compositor-dpms" ''
    case "''${XDG_CURRENT_DESKTOP:-}" in
      niri)
        ${getExe pkgs.niri} msg action "power-$1-monitors"
        ;;
      *)
        ${pkgs.hyprland}/bin/hyprctl dispatch dpms "$1"
        ;;
    esac
  '';

  monitor-attached = pkgs.writeShellScript "monitor-attached" ''
    hyprctl dispatch moveworkspacetomonitor 1 1
    hyprctl dispatch moveworkspacetomonitor 2 1
    hyprctl dispatch moveworkspacetomonitor 3 1
    hyprctl dispatch moveworkspacetomonitor 4 1
    hyprctl dispatch moveworkspacetomonitor 5 1
    hyprctl dispatch moveworkspacetomonitor 6 0
    hyprctl dispatch moveworkspacetomonitor 7 0
    hyprctl dispatch moveworkspacetomonitor 8 0
    hyprctl dispatch moveworkspacetomonitor 9 0
    hyprctl dispatch moveworkspacetomonitor 10 0
  '';

  hyprland-quake-terminal = pkgs.writeShellScript "hyprland-quake-terminal" ''
    if ${pkgs.hyprland}/bin/hyprctl clients -j | ${getExe pkgs.jq} -e 'any(.[]; .class == "org.my.quake")' >/dev/null; then
      ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.workspace.toggle_special("quake")'
    else
      ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.exec_cmd("[workspace special:quake; float; size 80% 45%; move 10% 20] ghostty --class=org.my.quake")'
    fi
  '';

  hyprland-sticky-popout = pkgs.writeShellScript "hyprland-sticky-popout" ''
    active=$(${pkgs.hyprland}/bin/hyprctl activewindow -j)
    [[ -z "$active" || "$active" == "{}" ]] && exit 0

    is_floating=$(printf '%s' "$active" | ${getExe pkgs.jq} -r '.floating // false')
    is_pinned=$(printf '%s' "$active" | ${getExe pkgs.jq} -r '.pinned // false')

    if [[ "$is_pinned" == "true" ]]; then
      ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.window.pin()'
      if [[ "$is_floating" == "true" ]]; then
        ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.window.float()'
      fi
    else
      if [[ "$is_floating" != "true" ]]; then
        ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.window.float()'
      fi
      ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.window.center()'
      ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.window.pin()'
    fi
  '';
in {
  options.modules.desktop.window-managers.hyprland = {
    enable = mkEnableOption "hyprland wm";

    wallpapersPath = mkOption {
      type = str;
    };

    keybindings = mkOption {
      type = attrsOf keybindingType;
      default = {};
      description = "Declarative Hyprland keybindings registry compiled into wayland.windowManager.hyprland.settings.bind.";
    };
  };

  config = mkIf cfg.enable {
    programs.zsh.shellGlobalAliases = {
      CL = "wl-copy";
    };

    home.packages = with pkgs; [
      alsa-utils
      arandr
      clipse
      grim
      papirus-icon-theme
      playerctl
      pulseaudio
      slurp
      wdisplays
      wev # event viewer
      wl-clipboard
      wlr-randr
      wshowkeys
      wtype
      xdg-utils
      xwayland
      ydotool
      jq
      hyprland-monitor-attached

      (makeDesktopItem {
        name = "reboot";
        desktopName = "System: Reboot";
        icon = "system-reboot";
        exec = "systemctl reboot";
      })
      (makeDesktopItem {
        name = "shutdown";
        desktopName = "System: Shut Down";
        icon = "system-shutdown";
        exec = "systemctl shutdown";
      })
    ];

    services = {
      hyprpolkitagent.enable = true;
      awww = {
        enable = true;
      };
      hypridle = {
        enable = true;
        settings = {
          general = {
            lock_cmd = "pidof ${getExe pkgs.hyprlock} || ${getExe pkgs.hyprlock}"; # avoid starting multiple hyprlock instances.
            before_sleep_cmd = "loginctl lock-session"; # lock before suspend.
            after_sleep_cmd = "${compositor-dpms} on"; # to avoid having to press a key twice to turn on the display.
          };

          listener = [
            {
              timeout = 300; # 5min
              on-timeout = "loginctl lock-session"; # lock screen when timeout has passed
            }
            {
              timeout = 330; # 5.5min
              on-timeout = "${compositor-dpms} off"; # screen off when timeout has passed
              on-resume = "${compositor-dpms} on && ${getExe pkgs.brightnessctl} -r"; # screen on when activity is detected
            }
          ];
        };
      };
    };

    systemd.user.services = {
      hypridle.Unit.ConditionEnvironment = lib.mkForce [
        "WAYLAND_DISPLAY"
        "XDG_CURRENT_DESKTOP=Hyprland"
      ];
      hyprpolkitagent.Unit.ConditionEnvironment = lib.mkForce [
        "WAYLAND_DISPLAY"
        "XDG_CURRENT_DESKTOP=Hyprland"
      ];
    };

    programs.hyprlock = {
      enable = true;
      settings = {
        general = {
          hide_cursor = true;
        };

        background = {
          monitor = "";
          color = "rgba(26,27,38,1.0)"; # #1a1b26 solid color
        };

        animations = {
          enabled = false;
        };

        input-field = {
          monitor = "";
          size = "600, 100";
          position = "0, 0";
          halign = "center";
          valign = "center";

          inner_color = "rgba(26,27,38,0.8)"; # #1a1b26 with opacity
          outer_color = "rgba(205,214,244,1.0)"; # #cdd6f4
          outline_thickness = 4;

          font_family = "CaskaydiaMono Nerd Font";
          font_color = "rgba(205,214,244,1.0)";

          placeholder_text = "Enter Password 󰈷 ";
          check_color = "rgba(68, 157, 171, 1.0)";
          fail_text = "Wrong";

          rounding = 0;
          shadow_passes = 0;
          fade_on_empty = false;
        };

        auth = {
          "fingerprint:enabled" = true;
        };
      };
    };

    modules.desktop.window-managers.hyprland.keybindings = let
      terminal = "ghostty";
      fileManager = "ghostty --class=org.my.yazi -e yazi";
      browser = "firefox";
      messenger = "signal-desktop";
      webapp = "${browser} --new-window";
      passwordManager = "bitwarden-desktop";
    in
      {
        # Ghostty terminal shortcuts
        "SUPER + slash" = {
          title = "Toggle Ghostty Quick Terminal";
          category = "Applications";
          keywords = ["ghostty" "terminal" "quick" "global"];
          action = ''hl.dsp.global(":LOGO+slash")'';
        };

        # Focus
        "SUPER + h" = {
          title = "Focus Left";
          category = "Navigation";
          keywords = ["focus" "window" "left"];
          action = ''hl.dsp.focus({ direction = "left" })'';
        };
        "SUPER + j" = {
          title = "Focus Down";
          category = "Navigation";
          keywords = ["focus" "window" "down"];
          action = ''hl.dsp.focus({ direction = "down" })'';
        };
        "SUPER + k" = {
          title = "Focus Up";
          category = "Navigation";
          keywords = ["focus" "window" "up"];
          action = ''hl.dsp.focus({ direction = "up" })'';
        };
        "SUPER + l" = {
          title = "Focus Right";
          category = "Navigation";
          keywords = ["focus" "window" "right"];
          action = ''hl.dsp.focus({ direction = "right" })'';
        };

        # Move
        "SUPER + SHIFT + h" = {
          title = "Move Window Left";
          category = "Window Management";
          keywords = ["move" "window" "left"];
          action = ''hl.dsp.window.move({ direction = "left" })'';
        };
        "SUPER + SHIFT + j" = {
          title = "Move Window Down";
          category = "Window Management";
          keywords = ["move" "window" "down"];
          action = ''hl.dsp.window.move({ direction = "down" })'';
        };
        "SUPER + SHIFT + k" = {
          title = "Move Window Up";
          category = "Window Management";
          keywords = ["move" "window" "up"];
          action = ''hl.dsp.window.move({ direction = "up" })'';
        };
        "SUPER + SHIFT + l" = {
          title = "Move Window Right";
          category = "Window Management";
          keywords = ["move" "window" "right"];
          action = ''hl.dsp.window.move({ direction = "right" })'';
        };

        # Monitor focus & move
        "SUPER + CTRL + h" = {
          title = "Focus Monitor Left";
          category = "Navigation";
          keywords = ["monitor" "output" "screen" "left"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch focusmonitor l";
        };
        "SUPER + CTRL + j" = {
          title = "Focus Monitor Down";
          category = "Navigation";
          keywords = ["monitor" "output" "screen" "down"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch focusmonitor d";
        };
        "SUPER + CTRL + k" = {
          title = "Focus Monitor Up";
          category = "Navigation";
          keywords = ["monitor" "output" "screen" "up"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch focusmonitor u";
        };
        "SUPER + CTRL + l" = {
          title = "Focus Monitor Right";
          category = "Navigation";
          keywords = ["monitor" "output" "screen" "right"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch focusmonitor r";
        };
        "SUPER + CTRL + SHIFT + h" = {
          title = "Move Window to Monitor Left";
          category = "Navigation";
          keywords = ["move" "monitor" "output" "left"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movewindow mon:l";
        };
        "SUPER + CTRL + SHIFT + j" = {
          title = "Move Window to Monitor Down";
          category = "Navigation";
          keywords = ["move" "monitor" "output" "down"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movewindow mon:d";
        };
        "SUPER + CTRL + SHIFT + k" = {
          title = "Move Window to Monitor Up";
          category = "Navigation";
          keywords = ["move" "monitor" "output" "up"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movewindow mon:u";
        };
        "SUPER + CTRL + SHIFT + l" = {
          title = "Move Window to Monitor Right";
          category = "Navigation";
          keywords = ["move" "monitor" "output" "right"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movewindow mon:r";
        };

        # Switch to workspace
        "SUPER + 1" = {
          title = "Switch to Workspace 1";
          category = "Workspaces";
          keywords = ["workspace" "1"];
          action = "hl.dsp.focus({ workspace = 1 })";
        };
        "SUPER + 2" = {
          title = "Switch to Workspace 2";
          category = "Workspaces";
          keywords = ["workspace" "2"];
          action = "hl.dsp.focus({ workspace = 2 })";
        };
        "SUPER + 3" = {
          title = "Switch to Workspace 3";
          category = "Workspaces";
          keywords = ["workspace" "3"];
          action = "hl.dsp.focus({ workspace = 3 })";
        };
        "SUPER + 4" = {
          title = "Switch to Workspace 4";
          category = "Workspaces";
          keywords = ["workspace" "4"];
          action = "hl.dsp.focus({ workspace = 4 })";
        };
        "SUPER + 5" = {
          title = "Switch to Workspace 5";
          category = "Workspaces";
          keywords = ["workspace" "5"];
          action = "hl.dsp.focus({ workspace = 5 })";
        };
        "SUPER + 6" = {
          title = "Switch to Workspace 6";
          category = "Workspaces";
          keywords = ["workspace" "6"];
          action = "hl.dsp.focus({ workspace = 6 })";
        };
        "SUPER + 7" = {
          title = "Switch to Workspace 7";
          category = "Workspaces";
          keywords = ["workspace" "7"];
          action = "hl.dsp.focus({ workspace = 7 })";
        };
        "SUPER + 8" = {
          title = "Switch to Workspace 8";
          category = "Workspaces";
          keywords = ["workspace" "8"];
          action = "hl.dsp.focus({ workspace = 8 })";
        };
        "SUPER + 9" = {
          title = "Switch to Workspace 9";
          category = "Workspaces";
          keywords = ["workspace" "9"];
          action = "hl.dsp.focus({ workspace = 9 })";
        };
        "SUPER + 0" = {
          title = "Switch to Workspace 10";
          category = "Workspaces";
          keywords = ["workspace" "10"];
          action = "hl.dsp.focus({ workspace = 10 })";
        };

        # Move container to workspace silently
        "SUPER + SHIFT + 1" = {
          title = "Move Window to Workspace 1";
          category = "Workspaces";
          keywords = ["move" "workspace" "1" "silent"];
          action = "hl.dsp.window.move({ workspace = 1, silent = true })";
        };
        "SUPER + SHIFT + 2" = {
          title = "Move Window to Workspace 2";
          category = "Workspaces";
          keywords = ["move" "workspace" "2" "silent"];
          action = "hl.dsp.window.move({ workspace = 2, silent = true })";
        };
        "SUPER + SHIFT + 3" = {
          title = "Move Window to Workspace 3";
          category = "Workspaces";
          keywords = ["move" "workspace" "3" "silent"];
          action = "hl.dsp.window.move({ workspace = 3, silent = true })";
        };
        "SUPER + SHIFT + 4" = {
          title = "Move Window to Workspace 4";
          category = "Workspaces";
          keywords = ["move" "workspace" "4" "silent"];
          action = "hl.dsp.window.move({ workspace = 4, silent = true })";
        };
        "SUPER + SHIFT + 5" = {
          title = "Move Window to Workspace 5";
          category = "Workspaces";
          keywords = ["move" "workspace" "5" "silent"];
          action = "hl.dsp.window.move({ workspace = 5, silent = true })";
        };
        "SUPER + SHIFT + 6" = {
          title = "Move Window to Workspace 6";
          category = "Workspaces";
          keywords = ["move" "workspace" "6" "silent"];
          action = "hl.dsp.window.move({ workspace = 6, silent = true })";
        };
        "SUPER + SHIFT + 7" = {
          title = "Move Window to Workspace 7";
          category = "Workspaces";
          keywords = ["move" "workspace" "7" "silent"];
          action = "hl.dsp.window.move({ workspace = 7, silent = true })";
        };
        "SUPER + SHIFT + 8" = {
          title = "Move Window to Workspace 8";
          category = "Workspaces";
          keywords = ["move" "workspace" "8" "silent"];
          action = "hl.dsp.window.move({ workspace = 8, silent = true })";
        };
        "SUPER + SHIFT + 9" = {
          title = "Move Window to Workspace 9";
          category = "Workspaces";
          keywords = ["move" "workspace" "9" "silent"];
          action = "hl.dsp.window.move({ workspace = 9, silent = true })";
        };
        "SUPER + SHIFT + 0" = {
          title = "Move Window to Workspace 10";
          category = "Workspaces";
          keywords = ["move" "workspace" "10" "silent"];
          action = "hl.dsp.window.move({ workspace = 10, silent = true })";
        };
        "SUPER + TAB" = {
          title = "Focus Previous Workspace";
          category = "Workspaces";
          keywords = ["previous" "back" "last" "workspace"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch workspace previous";
        };
        "SUPER + Page_Down" = {
          title = "Focus Next Workspace";
          category = "Workspaces";
          keywords = ["next" "down" "workspace"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch workspace e+1";
        };
        "SUPER + Page_Up" = {
          title = "Focus Previous Workspace in Order";
          category = "Workspaces";
          keywords = ["previous" "up" "workspace"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch workspace e-1";
        };
        "SUPER + CTRL + Page_Down" = {
          title = "Move Window to Next Workspace";
          category = "Workspaces";
          keywords = ["move" "next" "down" "workspace"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movetoworkspace e+1";
        };
        "SUPER + CTRL + Page_Up" = {
          title = "Move Window to Previous Workspace";
          category = "Workspaces";
          keywords = ["move" "previous" "up" "workspace"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch movetoworkspace e-1";
        };

        # Control tiling
        "SUPER + S" = {
          title = "Toggle Split Orientation";
          category = "Window Management";
          keywords = ["split" "dwindle" "layout"];
          action = ''hl.dsp.layout("togglesplit")'';
        };
        "SUPER + P" = {
          title = "Toggle Pseudo-Tiling";
          category = "Window Management";
          keywords = ["pseudo" "tiling"];
          action = "hl.dsp.window.pseudo()";
        };
        "SUPER + V" = {
          title = "Toggle Floating";
          category = "Window Management";
          keywords = ["float" "tile" "window"];
          action = ''hl.dsp.window.float({ action = "toggle" })'';
        };
        "SUPER + ALT + O" = {
          title = "Toggle Sticky Popout";
          category = "Window Management";
          keywords = ["pin" "sticky" "float" "popout"];
          exec = "${hyprland-sticky-popout}";
        };

        # Quake terminal & scratchpad
        "SUPER + grave" = {
          title = "Toggle Quake Terminal";
          category = "Scratchpad";
          keywords = ["quake" "terminal" "dropdown"];
          exec = "${hyprland-quake-terminal}";
        };
        "SUPER + SHIFT + grave" = {
          title = "Toggle Scratchpad";
          category = "Scratchpad";
          keywords = ["scratchpad" "special" "workspace"];
          action = ''hl.dsp.workspace.toggle_special("scratchpad")'';
        };
        "SUPER + CTRL + SHIFT + grave" = {
          title = "Move Window to Scratchpad";
          category = "Scratchpad";
          keywords = ["scratchpad" "send" "move" "special"];
          action = ''hl.dsp.window.move({ workspace = "special:scratchpad", silent = true })'';
        };

        # Screenshots
        "PRINT" = {
          title = "Screenshot Region";
          category = "Screenshots";
          keywords = ["screenshot" "region" "hyprshot"];
          exec = "${getExe pkgs.hyprshot} -m region";
        };
        "SHIFT + PRINT" = {
          title = "Screenshot Window";
          category = "Screenshots";
          keywords = ["screenshot" "window" "hyprshot"];
          exec = "${getExe pkgs.hyprshot} -m window";
        };
        "CTRL + PRINT" = {
          title = "Screenshot Output";
          category = "Screenshots";
          keywords = ["screenshot" "screen" "monitor" "output" "hyprshot"];
          exec = "${getExe pkgs.hyprshot} -m output";
        };

        # Color picker
        "SUPER + PRINT" = {
          title = "Color Picker";
          category = "Screenshots";
          keywords = ["color" "picker" "eyedropper" "hyprpicker"];
          exec = "${getExe pkgs.hyprpicker} -a";
        };

        # Start default apps
        "SUPER + return" = {
          title = "Open Terminal";
          category = "Applications";
          keywords = ["terminal" "ghostty" "shell"];
          exec = terminal;
        };
        "SUPER + SHIFT + F" = {
          title = "Open File Manager";
          category = "Applications";
          keywords = ["files" "yazi" "manager"];
          exec = fileManager;
        };
        "SUPER + B" = {
          title = "Open Browser";
          category = "Applications";
          keywords = ["browser" "firefox" "web"];
          exec = browser;
        };
        "SUPER + M" = {
          title = "Open Mail";
          category = "Applications";
          keywords = ["mail" "gmail" "email"];
          exec = "${webapp} gmail.com";
        };
        "SUPER + N" = {
          title = "Open Neovim";
          category = "Applications";
          keywords = ["nvim" "neovim" "editor"];
          exec = "${terminal} -e nvim";
        };
        "SUPER + T" = {
          title = "Open System Monitor";
          category = "Applications";
          keywords = ["btop" "monitor" "top" "cpu"];
          exec = "${terminal} -e btop";
        };
        "SUPER + SHIFT + D" = {
          title = "Open LazyDocker";
          category = "Applications";
          keywords = ["docker" "lazydocker" "containers"];
          exec = "${terminal} -e lazydocker";
        };
        "SUPER + G" = {
          title = "Open Signal";
          category = "Applications";
          keywords = ["signal" "chat" "messenger"];
          exec = messenger;
        };
        "SUPER + O" = {
          title = "Open Logseq";
          category = "Applications";
          keywords = ["logseq" "notes"];
          exec = "logseq";
        };
        "SUPER + SHIFT + V" = {
          title = "Open Password Manager";
          category = "Applications";
          keywords = ["bitwarden" "passwords" "vault"];
          exec = passwordManager;
        };
        "SUPER + E" = {
          title = "Open Calendar";
          category = "Applications";
          keywords = ["calendar" "google"];
          exec = "${webapp} calendar.google.com";
        };

        # Fullscreen & close
        "SUPER + F" = {
          title = "Toggle Fullscreen";
          category = "Window Management";
          keywords = ["fullscreen" "maximize"];
          action = "hl.dsp.window.fullscreen()";
        };
        "SUPER + SHIFT + M" = {
          title = "Maximize Window";
          category = "Window Management";
          keywords = ["maximize" "fullscreen" "monocle"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch fullscreen 1";
        };
        "SUPER + CTRL + C" = {
          title = "Center Floating Window";
          category = "Window Management";
          keywords = ["center" "float" "align"];
          action = "hl.dsp.window.center()";
        };
        "SUPER + SHIFT + q" = {
          title = "Close Window";
          category = "Window Management";
          keywords = ["close" "kill" "quit"];
          action = "hl.dsp.window.close()";
        };

        # Lock screen & session
        "SUPER + SHIFT + X" = lib.mkDefault {
          title = "Lock Screen";
          category = "Session";
          keywords = ["lock" "hyprlock" "screen"];
          exec = "${getExe pkgs.hyprlock}";
        };
        "SUPER + SHIFT + E" = {
          title = "Exit Hyprland";
          category = "Session";
          keywords = ["quit" "exit" "logout" "session"];
          exec = "${pkgs.hyprland}/bin/hyprctl dispatch exit";
        };
        "SUPER + CTRL + SHIFT + P" = {
          title = "Power Off Monitors";
          category = "Session";
          keywords = ["dpms" "screen" "display" "sleep" "off"];
          exec = "${compositor-dpms} off";
        };

        # Shortcut help
        "SUPER + SHIFT + Slash" = {
          title = lib.mkDefault "Show Keybindings Help";
          category = lib.mkDefault "Session";
          keywords = lib.mkDefault ["help" "shortcuts" "keybinds" "overlay"];
          exec = lib.mkDefault "${getExe hyprland-help-keybinds}";
        };

        # Resize windows
        "SUPER + R" = {
          title = "Enter Resize Mode";
          category = "Window Management";
          keywords = ["resize" "submap" "mode"];
          action = ''hl.dsp.submap("resize")'';
        };
        "SUPER + ALT + h" = {
          title = "Resize Window Left";
          category = "Window Management";
          keywords = ["resize" "shrink" "left"];
          action = "hl.dsp.window.resize({ x = -50, y = 0, relative = true })";
        };
        "SUPER + ALT + j" = {
          title = "Resize Window Down";
          category = "Window Management";
          keywords = ["resize" "grow" "down"];
          action = "hl.dsp.window.resize({ x = 0, y = 50, relative = true })";
        };
        "SUPER + ALT + k" = {
          title = "Resize Window Up";
          category = "Window Management";
          keywords = ["resize" "shrink" "up"];
          action = "hl.dsp.window.resize({ x = 0, y = -50, relative = true })";
        };
        "SUPER + ALT + l" = {
          title = "Resize Window Right";
          category = "Window Management";
          keywords = ["resize" "grow" "right"];
          action = "hl.dsp.window.resize({ x = 50, y = 0, relative = true })";
        };

        # Move/resize windows with mainMod + LMB and dragging
        "SUPER + mouse:272" = {
          title = "Drag Window with Mouse";
          category = "Window Management";
          keywords = ["mouse" "drag" "move"];
          opts = {mouse = true;};
          action = "hl.dsp.window.drag()";
        };
        "SUPER + SHIFT + mouse:272" = {
          title = "Resize Window with Mouse";
          category = "Window Management";
          keywords = ["mouse" "resize"];
          opts = {mouse = true;};
          action = "hl.dsp.window.resize()";
        };

        # Laptop multimedia keys for volume and LCD brightness
        "XF86AudioRaiseVolume" = {
          title = "Raise Volume";
          category = "Media";
          keywords = ["volume" "audio" "up" "louder"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+";
        };
        "XF86AudioLowerVolume" = {
          title = "Lower Volume";
          category = "Media";
          keywords = ["volume" "audio" "down" "quieter"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-";
        };
        "XF86AudioMute" = {
          title = "Toggle Audio Mute";
          category = "Media";
          keywords = ["volume" "audio" "mute"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
        };
        "XF86AudioMicMute" = {
          title = "Toggle Microphone Mute";
          category = "Media";
          keywords = ["microphone" "mic" "mute"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
        };
        "XF86MonBrightnessUp" = {
          title = "Increase Brightness";
          category = "Media";
          keywords = ["brightness" "backlight" "up"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${getExe pkgs.brightnessctl} -e4 -n2 set 5%+";
        };
        "XF86MonBrightnessDown" = {
          title = "Decrease Brightness";
          category = "Media";
          keywords = ["brightness" "backlight" "down"];
          opts = {
            locked = true;
            repeating = true;
          };
          exec = "${getExe pkgs.brightnessctl} -e4 -n2 set 5%-";
        };
        "XF86AudioPlay" = {
          title = "Play / Pause Media";
          category = "Media";
          keywords = ["media" "music" "play" "pause" "playerctl"];
          opts = {
            locked = true;
          };
          exec = "${getExe pkgs.playerctl} play-pause";
        };
        "XF86AudioPause" = {
          title = "Pause Media";
          category = "Media";
          keywords = ["media" "music" "pause" "playerctl"];
          opts = {
            locked = true;
          };
          exec = "${getExe pkgs.playerctl} pause";
        };
        "XF86AudioNext" = {
          title = "Next Track";
          category = "Media";
          keywords = ["media" "music" "next" "skip" "playerctl"];
          opts = {
            locked = true;
          };
          exec = "${getExe pkgs.playerctl} next";
        };
        "XF86AudioPrev" = {
          title = "Previous Track";
          category = "Media";
          keywords = ["media" "music" "previous" "back" "playerctl"];
          opts = {
            locked = true;
          };
          exec = "${getExe pkgs.playerctl} previous";
        };
        "XF86AudioStop" = {
          title = "Stop Media";
          category = "Media";
          keywords = ["media" "music" "stop" "playerctl"];
          opts = {
            locked = true;
          };
          exec = "${getExe pkgs.playerctl} stop";
        };
      }
      // lib.optionalAttrs config.modules.desktop.extensions.rofi.enable {
        "SUPER + SHIFT + C" = {
          title = "Clipboard History";
          category = "Applications";
          keywords = ["clipboard" "cliphist" "paste" "history"];
          exec = "${pkgs.cliphist}/bin/cliphist list | ${config.programs.rofi.finalPackage}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | wl-copy";
        };
      }
      // lib.optionalAttrs config.modules.desktop.tools.ocr.enable {
        "SUPER + CTRL + PRINT" = {
          title = "OCR Region";
          category = "Screenshots";
          keywords = ["ocr" "text" "extract" "screenshot"];
          exec = "${getExe config.modules.desktop.tools.ocr.package}";
        };
      }
      // lib.optionalAttrs config.modules.desktop.tools.satty.enable {
        "SUPER + SHIFT + PRINT" = {
          title = "Annotated Screenshot (Satty)";
          category = "Screenshots";
          keywords = ["screenshot" "annotate" "redact" "satty"];
          exec = "${getExe config.modules.desktop.tools.satty.package}";
        };
      }
      // lib.optionalAttrs config.modules.desktop.tools.screen-recorder.enable {
        "ALT + PRINT" = {
          title = "Toggle Screen Recording";
          category = "Screenshots";
          keywords = ["record" "video" "screen" "capture"];
          exec = "${getExe config.modules.desktop.tools.screen-recorder.package}";
        };
      };

    wayland.windowManager.hyprland = let
      mkBind = key: action: {
        _args = [
          key
          (lib.generators.mkLuaInline action)
        ];
      };

      mkBindOpts = key: action: opts: {
        _args = [
          key
          (lib.generators.mkLuaInline action)
          opts
        ];
      };
    in {
      enable = true;

      configType = "lua";

      xwayland.enable = true;

      settings = {
        config = {
          ecosystem = {
            no_update_news = true;
          };

          input = {
            kb_layout = "us";
            kb_variant = "altgr-intl";
            kb_options = "caps:ctrl_modifier";
            kb_model = "pc104";
            repeat_delay = 200;
            repeat_rate = 35;
            follow_mouse = 1;

            natural_scroll = true;

            accel_profile = "adaptive";

            touchpad = {
              middle_button_emulation = true;
              scroll_factor = 2.0;
              natural_scroll = true;
            };
          };

          general = {
            gaps_in = 5;
            gaps_out = 10;

            border_size = 2;

            col = {
              active_border = {
                colors = [
                  "rgba(33ccffee)"
                  "rgba(00ff99ee)"
                ];
                angle = 45;
              };
              inactive_border = "rgba(595959aa)";
            };

            # Set to true enable resizing windows by clicking and dragging on borders and gaps
            resize_on_border = false;

            # Please see https://wiki.hypr.land/configuring/extra/tearing/ before you turn this on
            allow_tearing = false;

            layout = "dwindle";
          };

          decoration = {
            rounding = 0;

            shadow = {
              enabled = true;
              range = 2;
              render_power = 3;
              color = "rgba(1a1a1aee)";
            };

            blur = {
              enabled = true;
              size = 3;
              passes = 1;

              vibrancy = 0.1696;
            };
          };

          animations = {
            enabled = true;
          };

          dwindle = {
            preserve_split = true; # Needed for togglesplit to work
            force_split = 2; # Always split on the right
          };

          master = {
            new_status = "master";
          };

          misc = {
            disable_hyprland_logo = true;
            disable_splash_rendering = true;
          };
        };

        monitor = [
          {
            output = "DP-2";
            mode = "3840x2160";
            position = "0x0";
            scale = 1;
            transform = 1;
          }
          {
            output = "DP-3";
            mode = "3840x2160";
            position = "2160x529";
            scale = 1;
          }
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 1;
          }
        ];

        gesture = [
          {
            fingers = 3;
            direction = "horizontal";
            action = "workspace";
          }
        ];

        curve = [
          {
            _args = [
              "easeOutQuint"
              {
                type = "bezier";
                points = [
                  [0.23 1]
                  [0.32 1]
                ];
              }
            ];
          }
          {
            _args = [
              "easeInOutCubic"
              {
                type = "bezier";
                points = [
                  [0.65 0.05]
                  [0.36 1]
                ];
              }
            ];
          }
          {
            _args = [
              "linear"
              {
                type = "bezier";
                points = [
                  [0 0]
                  [1 1]
                ];
              }
            ];
          }
          {
            _args = [
              "almostLinear"
              {
                type = "bezier";
                points = [
                  [0.5 0.5]
                  [0.75 1.0]
                ];
              }
            ];
          }
          {
            _args = [
              "quick"
              {
                type = "bezier";
                points = [
                  [0.15 0]
                  [0.1 1]
                ];
              }
            ];
          }
        ];

        animation = [
          {
            leaf = "global";
            enabled = true;
            speed = 10;
            bezier = "default";
          }
          {
            leaf = "border";
            enabled = true;
            speed = 5.39;
            bezier = "easeOutQuint";
          }
          {
            leaf = "windows";
            enabled = true;
            speed = 4.79;
            bezier = "easeOutQuint";
          }
          {
            leaf = "windowsIn";
            enabled = true;
            speed = 4.1;
            bezier = "easeOutQuint";
            style = "popin 87%";
          }
          {
            leaf = "windowsOut";
            enabled = true;
            speed = 1.49;
            bezier = "linear";
            style = "popin 87%";
          }
          {
            leaf = "fadeIn";
            enabled = true;
            speed = 1.73;
            bezier = "almostLinear";
          }
          {
            leaf = "fadeOut";
            enabled = true;
            speed = 1.46;
            bezier = "almostLinear";
          }
          {
            leaf = "fade";
            enabled = true;
            speed = 3.03;
            bezier = "quick";
          }
          {
            leaf = "layers";
            enabled = true;
            speed = 3.81;
            bezier = "easeOutQuint";
          }
          {
            leaf = "layersIn";
            enabled = true;
            speed = 4;
            bezier = "easeOutQuint";
            style = "fade";
          }
          {
            leaf = "layersOut";
            enabled = true;
            speed = 1.5;
            bezier = "linear";
            style = "fade";
          }
          {
            leaf = "fadeLayersIn";
            enabled = true;
            speed = 1.79;
            bezier = "almostLinear";
          }
          {
            leaf = "fadeLayersOut";
            enabled = true;
            speed = 1.39;
            bezier = "almostLinear";
          }
          {
            leaf = "workspaces";
            enabled = false;
            speed = 0;
            bezier = "ease";
          }
        ];

        workspace_rule = [
          {
            workspace = "1";
            monitor = "DP-3";
            default = true;
            persistent = true;
          }
          {
            workspace = "2";
            monitor = "DP-3";
          }
          {
            workspace = "3";
            monitor = "DP-3";
          }
          {
            workspace = "4";
            monitor = "DP-3";
          }
          {
            workspace = "5";
            monitor = "DP-3";
          }
          {
            workspace = "6";
            monitor = "DP-3";
          }
          {
            workspace = "7";
            monitor = "DP-2";
          }
          {
            workspace = "8";
            monitor = "DP-2";
          }
          {
            workspace = "9";
            monitor = "DP-2";
          }
          {
            workspace = "10";
            monitor = "DP-2";
            default = true;
            persistent = true;
          }
        ];

        window_rule =
          [
            {
              match.class = "^(org.twosheds.iwgtk|[Bb]lueman-manager|[Bb]lueman-adapters|org.blueman.Manager|org.blueman.Adapters)$";
              float = true;
            }
            {
              match.class = "^([Bb]lueman-manager|[Bb]lueman-adapters|org.blueman.Manager|org.blueman.Adapters)$";
              size = "800 600";
            }
            {
              match.tag = "password-manager";
              float = true;
              size = "monitor_w*0.5 monitor_h*0.5";
            }
            {
              match.class = "^(org.my.yazi)$";
              float = true;
              size = "monitor_w*0.7 monitor_h*0.7";
            }
            {
              match.class = "^(org.my.quake)$";
              float = true;
              size = "monitor_w*0.8 monitor_h*0.45";
              move = "(monitor_w-window_w)/2 20";
              workspace = "special:quake";
            }
            {
              match.class = "^(org\\.my\\.tokscale)$";
              float = true;
              center = true;
              size = "monitor_w*0.9 monitor_h*0.9";
            }
          ]
          ++ lib.optionals config.modules.desktop.tools.satty.enable [
            {
              match.class = "^(com\\.gabm\\.satty)$";
              float = true;
              center = true;
            }
          ];

        on = [
          {
            _args = [
              "hyprland.start"
              (lib.generators.mkLuaInline ''
                function()
                  hl.exec_cmd(${lib.generators.toLua {} "${getExe pkgs.wl-clip-persist} --clipboard regular & ${getExe pkgs.clipse} -listen"})
                  hl.exec_cmd(${lib.generators.toLua {} "${getExe pkgs.hyprland-monitor-attached} ${monitor-attached}"})
                  hl.exec_cmd(${lib.generators.toLua {} "${getExe pkgs.awww} img $(find -L ${cfg.wallpapersPath} -maxdepth 1 -type f | shuf -n 1)"})
                end'')
            ];
          }
        ];

        bind = lib.mapAttrsToList compileBind cfg.keybindings;
      };

      submaps.resize.settings.bind = [
        (mkBindOpts "h" "hl.dsp.window.resize({ x = -50, y = 0, relative = true })" {repeating = true;})
        (mkBindOpts "j" "hl.dsp.window.resize({ x = 0, y = 50, relative = true })" {repeating = true;})
        (mkBindOpts "k" "hl.dsp.window.resize({ x = 0, y = -50, relative = true })" {repeating = true;})
        (mkBindOpts "l" "hl.dsp.window.resize({ x = 50, y = 0, relative = true })" {repeating = true;})
        (mkBindOpts "SHIFT + h" "hl.dsp.window.resize({ x = -10, y = 0, relative = true })" {repeating = true;})
        (mkBindOpts "SHIFT + j" "hl.dsp.window.resize({ x = 0, y = 10, relative = true })" {repeating = true;})
        (mkBindOpts "SHIFT + k" "hl.dsp.window.resize({ x = 0, y = -10, relative = true })" {repeating = true;})
        (mkBindOpts "SHIFT + l" "hl.dsp.window.resize({ x = 10, y = 0, relative = true })" {repeating = true;})
        (mkBind "escape" ''hl.dsp.submap("reset")'')
      ];
    };
  };
}
