{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkOption mkIf getExe;
  inherit (lib.types) str;

  cfg = config.modules.desktop.window-managers.hyprland;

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

    wayland.windowManager.hyprland = {
      enable = true;

      configType = "hyprlang";

      xwayland.enable = true;

      settings = {
        "$terminal" = "ghostty";
        "$fileManager" = "ghostty --class=org.my.yazi -e yazi";
        "$browser" = "firefox";
        "$music" = "spotify";
        "$messenger" = "signal-desktop";
        "$webapp" = "$browser --new-window";
        "$passwordManager" = "bitwarden-desktop";

        "$mod" = "SUPER";

        ecosystem = {
          no_update_news = true;
        };

        monitor = [
          "DP-2, 3840x2160, 0x0, 1, transform, 1"
          "DP-3, 3840x2160, 2160x529, 1"
          ", preferred, auto, 1"
        ];

        input = {
          kb_layout = "us";
          kb_variant = "altgr-intl";
          kb_options = "caps:ctrl_modifier";
          kb_model = "pc104";
          repeat_delay = "200";
          repeat_rate = "35";
          follow_mouse = 1;

          natural_scroll = true;

          accel_profile = "adaptive";

          touchpad = {
            middle_button_emulation = true;
            scroll_factor = "2.0";
            natural_scroll = true;
          };
        };

        gesture = "3, horizontal, workspace";

        bind =
          [
            # ghostty terminal shortcuts
            "$mod, slash, global, :LOGO+slash"

            # Focus
            "$mod, h, movefocus, l"
            "$mod, j, movefocus, d"
            "$mod, k, movefocus, u"
            "$mod, l, movefocus, r"

            # Move
            "$mod SHIFT, h, movewindow, l"
            "$mod SHIFT, j, movewindow, d"
            "$mod SHIFT, k, movewindow, u"
            "$mod SHIFT, l, movewindow, r"

            # Swtich to workspace
            "$mod, 1, workspace, 1"
            "$mod, 2, workspace, 2"
            "$mod, 3, workspace, 3"
            "$mod, 4, workspace, 4"
            "$mod, 5, workspace, 5"
            "$mod, 6, workspace, 6"
            "$mod, 7, workspace, 7"
            "$mod, 8, workspace, 8"
            "$mod, 9, workspace, 9"
            "$mod, 0, workspace, 10"

            # Move container to workspace
            "$mod SHIFT, 1, movetoworkspacesilent, 1"
            "$mod SHIFT, 2, movetoworkspacesilent, 2"
            "$mod SHIFT, 3, movetoworkspacesilent, 3"
            "$mod SHIFT, 4, movetoworkspacesilent, 4"
            "$mod SHIFT, 5, movetoworkspacesilent, 5"
            "$mod SHIFT, 6, movetoworkspacesilent, 6"
            "$mod SHIFT, 7, movetoworkspacesilent, 7"
            "$mod SHIFT, 8, movetoworkspacesilent, 8"
            "$mod SHIFT, 9, movetoworkspacesilent, 9"
            "$mod SHIFT, 0, movetoworkspacesilent, 10"

            # Control tiling
            "$mod, S, layoutmsg, togglesplit"
            "$mod, P, pseudo, # dwindle"
            "$mod, V, togglefloating,"
            "$mod ALT, O, exec, ${hyprland-sticky-popout}"

            # Quake terminal & scratchpad
            "$mod, grave, exec, ${hyprland-quake-terminal}"
            "$mod SHIFT, grave, togglespecialworkspace, scratchpad"
            "$mod CTRL SHIFT, grave, movetoworkspacesilent, special:scratchpad"

            # Screenshots
            ", PRINT, exec, ${getExe pkgs.hyprshot} -m region"
            "SHIFT, PRINT, exec, ${getExe pkgs.hyprshot} -m window"
            "CTRL, PRINT, exec, ${getExe pkgs.hyprshot} -m output"

            # Color picker
            "$mod, PRINT, exec, ${getExe pkgs.hyprpicker} -a"

            # clipboard
            "$mod Shift, C, exec, ${pkgs.cliphist}/bin/cliphist list | ${config.programs.rofi.finalPackage}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | wl-copy"

            # Start default apps
            "$mod, return, exec, $terminal"
            "$mod SHIFT, F, exec, $fileManager"
            "$mod, B, exec, $browser"
            "$mod, M, exec, $webapp gmail.com"
            "$mod, N, exec, $terminal -e nvim"
            "$mod, T, exec, $terminal -e btop"
            "$mod SHIFT, D, exec, $terminal -e lazydocker"
            "$mod, G, exec, $messenger"
            "$mod, O, exec, logseq"
            "$mod SHIFT, V, exec, $passwordManager"
            "$mod, E, exec, $webapp calendar.google.com"

            # fullscreen
            "$mod, F, fullscreen"

            # kill app
            "$mod SHIFT, q, killactive"

            # lock screen
            "$mod SHIFT, X, exec, ${getExe pkgs.hyprlock}"

            # shortcut help
            "$mod SHIFT, Slash, exec, ${getExe hyprland-help-keybinds}"

            # resize windows
            "$mod, R, submap, resize"
            "$mod ALT, h, resizeactive, -50 0"
            "$mod ALT, j, resizeactive, 0 50"
            "$mod ALT, k, resizeactive, 0 -50"
            "$mod ALT, l, resizeactive, 50 0"
          ]
          ++ lib.optionals config.modules.desktop.tools.ocr.enable [
            # Region OCR
            "$mod CTRL, PRINT, exec, ${getExe config.modules.desktop.tools.ocr.package}"
          ]
          ++ lib.optionals config.modules.desktop.tools.satty.enable [
            # Annotated & redacted region screenshot (satty)
            "$mod SHIFT, PRINT, exec, ${getExe config.modules.desktop.tools.satty.package}"
          ];

        bindm = [
          # Move/resize windows with mainMod + LMB/RMB and dragging
          "$mod, mouse:272, movewindow"
          "$mod SHIFT, mouse:272, resizewindow"
        ];

        bindel = [
          # Laptop multimedia keys for volume and LCD brightness
          ",XF86AudioRaiseVolume, exec, ${pkgs.wireplumber}/bin/wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"
          ",XF86AudioLowerVolume, exec, ${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"
          ",XF86AudioMute, exec, ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
          ",XF86AudioMicMute, exec, ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"
          ",XF86MonBrightnessUp, exec, ${getExe pkgs.brightnessctl} -e4 -n2 set 5%+"
          ",XF86MonBrightnessDown, exec, ${getExe pkgs.brightnessctl} -e4 -n2 set 5%-"
        ];

        exec-once = [
          "${getExe pkgs.wl-clip-persist} --clipboard regular & ${getExe pkgs.clipse} -listen"
          "${getExe pkgs.hyprland-monitor-attached} ${monitor-attached}"
          # Home Manager installs wallpapers as symlinks; follow them when selecting one.
          "${getExe pkgs.awww} img $(find -L ${cfg.wallpapersPath} -maxdepth 1 -type f | shuf -n 1)"
        ];

        workspace = [
          "1, monitor:DP-3, default:true, persistent:true"
          "2, monitor:DP-3"
          "3, monitor:DP-3"
          "4, monitor:DP-3"
          "5, monitor:DP-3"
          "6, monitor:DP-3"
          "7, monitor:DP-2"
          "8, monitor:DP-2"
          "9, monitor:DP-2"
          "10, monitor:DP-2, default:true, persistent:true"
        ];

        windowrule =
          [
            "match:class ^(org.twosheds.iwgtk|[Bb]lueman-manager|[Bb]lueman-adapters|org.blueman.Manager|org.blueman.Adapters)$, float on"
            "match:class ^([Bb]lueman-manager|[Bb]lueman-adapters|org.blueman.Manager|org.blueman.Adapters)$, size 800 600"
            "match:tag password-manager, float on, size monitor_w*0.5 monitor_h*0.5"
            "match:class ^(org.my.yazi)$, float on"
            "match:class ^(org.my.yazi)$, size monitor_w*0.7 monitor_h*0.7"
            "match:class ^(org.my.quake)$, float on"
            "match:class ^(org.my.quake)$, size monitor_w*0.8 monitor_h*0.45"
            "match:class ^(org.my.quake)$, move (monitor_w-window_w)/2 20"
            "match:class ^(org.my.quake)$, workspace special:quake"
          ]
          ++ lib.optionals config.modules.desktop.tools.satty.enable [
            "match:class ^(com\\.gabm\\.satty)$, float on"
            "match:class ^(com\\.gabm\\.satty)$, center on"
          ];

        general = {
          gaps_in = 5;
          gaps_out = 10;

          border_size = 2;

          # https://wiki.hyprland.org/Configuring/Variables/#variable-types for info about colors
          "col.active_border" = "rgba(33ccffee) rgba(00ff99ee) 45deg";
          "col.inactive_border" = "rgba(595959aa)";

          # Set to true enable resizing windows by clicking and dragging on borders and gaps
          resize_on_border = false;

          # Please see https://wiki.hyprland.org/Configuring/Tearing/ before you turn this on
          allow_tearing = false;

          layout = "dwindle";
        };

        # https://wiki.hyprland.org/Configuring/Variables/#decoration
        decoration = {
          rounding = 0;

          shadow = {
            enabled = true;
            range = 2;
            render_power = 3;
            color = "rgba(1a1a1aee)";
          };

          # https://wiki.hyprland.org/Configuring/Variables/#blur
          blur = {
            enabled = true;
            size = 3;
            passes = 1;

            vibrancy = 0.1696;
          };
        };

        # https://wiki.hyprland.org/Configuring/Variables/#animations
        animations = {
          enabled = "yes";

          # Default animations, see https://wiki.hyprland.org/Configuring/Animations/ for more

          bezier = [
            "easeOutQuint,0.23,1,0.32,1"
            "easeInOutCubic,0.65,0.05,0.36,1"
            "linear,0,0,1,1"
            "almostLinear,0.5,0.5,0.75,1.0"
            "quick,0.15,0,0.1,1"
          ];

          animation = [
            "global, 1, 10, default"
            "border, 1, 5.39, easeOutQuint"
            "windows, 1, 4.79, easeOutQuint"
            "windowsIn, 1, 4.1, easeOutQuint, popin 87%"
            "windowsOut, 1, 1.49, linear, popin 87%"
            "fadeIn, 1, 1.73, almostLinear"
            "fadeOut, 1, 1.46, almostLinear"
            "fade, 1, 3.03, quick"
            "layers, 1, 3.81, easeOutQuint"
            "layersIn, 1, 4, easeOutQuint, fade"
            "layersOut, 1, 1.5, linear, fade"
            "fadeLayersIn, 1, 1.79, almostLinear"
            "fadeLayersOut, 1, 1.39, almostLinear"
            "workspaces, 0, 0, ease"
          ];
        };

        # See https://wiki.hyprland.org/Configuring/Dwindle-Layout/ for more
        dwindle = {
          preserve_split = true; # Needed for togglesplit to work
          force_split = 2; # Always split on the right
        };

        # See https://wiki.hyprland.org/Configuring/Master-Layout/ for more
        master = {
          new_status = "master";
        };

        # https://wiki.hyprland.org/Configuring/Variables/#misc
        misc = {
          disable_hyprland_logo = true;
          disable_splash_rendering = true;
        };
      };

      extraConfig = ''
        submap = resize
        binde = , h, resizeactive, -50 0
        binde = , j, resizeactive, 0 50
        binde = , k, resizeactive, 0 -50
        binde = , l, resizeactive, 50 0
        binde = Shift, h, resizeactive, -10 0
        binde = Shift, j, resizeactive, 0 10
        binde = Shift, k, resizeactive, 0 -10
        binde = Shift, l, resizeactive, 10 0
        bind = , escape, submap, reset
        submap = reset
      '';
    };
  };
}
