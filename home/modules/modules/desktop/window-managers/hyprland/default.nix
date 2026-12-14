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

    wayland.windowManager.hyprland = let
      terminal = "ghostty";
      fileManager = "ghostty --class=org.my.yazi -e yazi";
      browser = "firefox";
      messenger = "signal-desktop";
      webapp = "${browser} --new-window";
      passwordManager = "bitwarden-desktop";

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

      mkExec = key: cmd:
        mkBind key "hl.dsp.exec_cmd(${lib.generators.toLua {} cmd})";

      mkExecOpts = key: cmd: opts:
        mkBindOpts key "hl.dsp.exec_cmd(${lib.generators.toLua {} cmd})" opts;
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

        bind =
          [
            # ghostty terminal shortcuts
            (mkBind "SUPER + slash" ''hl.dsp.global(":LOGO+slash")'')

            # Focus
            (mkBind "SUPER + h" ''hl.dsp.focus({ direction = "left" })'')
            (mkBind "SUPER + j" ''hl.dsp.focus({ direction = "down" })'')
            (mkBind "SUPER + k" ''hl.dsp.focus({ direction = "up" })'')
            (mkBind "SUPER + l" ''hl.dsp.focus({ direction = "right" })'')

            # Move
            (mkBind "SUPER + SHIFT + h" ''hl.dsp.window.move({ direction = "left" })'')
            (mkBind "SUPER + SHIFT + j" ''hl.dsp.window.move({ direction = "down" })'')
            (mkBind "SUPER + SHIFT + k" ''hl.dsp.window.move({ direction = "up" })'')
            (mkBind "SUPER + SHIFT + l" ''hl.dsp.window.move({ direction = "right" })'')

            # Switch to workspace
            (mkBind "SUPER + 1" "hl.dsp.focus({ workspace = 1 })")
            (mkBind "SUPER + 2" "hl.dsp.focus({ workspace = 2 })")
            (mkBind "SUPER + 3" "hl.dsp.focus({ workspace = 3 })")
            (mkBind "SUPER + 4" "hl.dsp.focus({ workspace = 4 })")
            (mkBind "SUPER + 5" "hl.dsp.focus({ workspace = 5 })")
            (mkBind "SUPER + 6" "hl.dsp.focus({ workspace = 6 })")
            (mkBind "SUPER + 7" "hl.dsp.focus({ workspace = 7 })")
            (mkBind "SUPER + 8" "hl.dsp.focus({ workspace = 8 })")
            (mkBind "SUPER + 9" "hl.dsp.focus({ workspace = 9 })")
            (mkBind "SUPER + 0" "hl.dsp.focus({ workspace = 10 })")

            # Move container to workspace silently
            (mkBind "SUPER + SHIFT + 1" "hl.dsp.window.move({ workspace = 1, silent = true })")
            (mkBind "SUPER + SHIFT + 2" "hl.dsp.window.move({ workspace = 2, silent = true })")
            (mkBind "SUPER + SHIFT + 3" "hl.dsp.window.move({ workspace = 3, silent = true })")
            (mkBind "SUPER + SHIFT + 4" "hl.dsp.window.move({ workspace = 4, silent = true })")
            (mkBind "SUPER + SHIFT + 5" "hl.dsp.window.move({ workspace = 5, silent = true })")
            (mkBind "SUPER + SHIFT + 6" "hl.dsp.window.move({ workspace = 6, silent = true })")
            (mkBind "SUPER + SHIFT + 7" "hl.dsp.window.move({ workspace = 7, silent = true })")
            (mkBind "SUPER + SHIFT + 8" "hl.dsp.window.move({ workspace = 8, silent = true })")
            (mkBind "SUPER + SHIFT + 9" "hl.dsp.window.move({ workspace = 9, silent = true })")
            (mkBind "SUPER + SHIFT + 0" "hl.dsp.window.move({ workspace = 10, silent = true })")

            # Control tiling
            (mkBind "SUPER + S" ''hl.dsp.layout("togglesplit")'')
            (mkBind "SUPER + P" "hl.dsp.window.pseudo()")
            (mkBind "SUPER + V" ''hl.dsp.window.float({ action = "toggle" })'')
            (mkExec "SUPER + ALT + O" "${hyprland-sticky-popout}")

            # Quake terminal & scratchpad
            (mkExec "SUPER + grave" "${hyprland-quake-terminal}")
            (mkBind "SUPER + SHIFT + grave" ''hl.dsp.workspace.toggle_special("scratchpad")'')
            (mkBind "SUPER + CTRL + SHIFT + grave" ''hl.dsp.window.move({ workspace = "special:scratchpad", silent = true })'')

            # Screenshots
            (mkExec "PRINT" "${getExe pkgs.hyprshot} -m region")
            (mkExec "SHIFT + PRINT" "${getExe pkgs.hyprshot} -m window")
            (mkExec "CTRL + PRINT" "${getExe pkgs.hyprshot} -m output")

            # Color picker
            (mkExec "SUPER + PRINT" "${getExe pkgs.hyprpicker} -a")

            # clipboard
            (mkExec "SUPER + SHIFT + C" "${pkgs.cliphist}/bin/cliphist list | ${config.programs.rofi.finalPackage}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | wl-copy")

            # Start default apps
            (mkExec "SUPER + return" terminal)
            (mkExec "SUPER + SHIFT + F" fileManager)
            (mkExec "SUPER + B" browser)
            (mkExec "SUPER + M" "${webapp} gmail.com")
            (mkExec "SUPER + N" "${terminal} -e nvim")
            (mkExec "SUPER + T" "${terminal} -e btop")
            (mkExec "SUPER + SHIFT + D" "${terminal} -e lazydocker")
            (mkExec "SUPER + G" messenger)
            (mkExec "SUPER + O" "logseq")
            (mkExec "SUPER + SHIFT + V" passwordManager)
            (mkExec "SUPER + E" "${webapp} calendar.google.com")

            # fullscreen
            (mkBind "SUPER + F" "hl.dsp.window.fullscreen()")

            # kill app
            (mkBind "SUPER + SHIFT + q" "hl.dsp.window.close()")

            # lock screen
            (mkExec "SUPER + SHIFT + X" "${getExe pkgs.hyprlock}")

            # shortcut help
            (mkExec "SUPER + SHIFT + Slash" "${getExe hyprland-help-keybinds}")

            # resize windows
            (mkBind "SUPER + R" ''hl.dsp.submap("resize")'')
            (mkBind "SUPER + ALT + h" "hl.dsp.window.resize({ x = -50, y = 0, relative = true })")
            (mkBind "SUPER + ALT + j" "hl.dsp.window.resize({ x = 0, y = 50, relative = true })")
            (mkBind "SUPER + ALT + k" "hl.dsp.window.resize({ x = 0, y = -50, relative = true })")
            (mkBind "SUPER + ALT + l" "hl.dsp.window.resize({ x = 50, y = 0, relative = true })")

            # Move/resize windows with mainMod + LMB/RMB and dragging
            (mkBindOpts "SUPER + mouse:272" "hl.dsp.window.drag()" {mouse = true;})
            (mkBindOpts "SUPER + SHIFT + mouse:272" "hl.dsp.window.resize()" {mouse = true;})

            # Laptop multimedia keys for volume and LCD brightness
            (mkExecOpts "XF86AudioRaiseVolume" "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+" {
              locked = true;
              repeating = true;
            })
            (mkExecOpts "XF86AudioLowerVolume" "${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-" {
              locked = true;
              repeating = true;
            })
            (mkExecOpts "XF86AudioMute" "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" {
              locked = true;
              repeating = true;
            })
            (mkExecOpts "XF86AudioMicMute" "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle" {
              locked = true;
              repeating = true;
            })
            (mkExecOpts "XF86MonBrightnessUp" "${getExe pkgs.brightnessctl} -e4 -n2 set 5%+" {
              locked = true;
              repeating = true;
            })
            (mkExecOpts "XF86MonBrightnessDown" "${getExe pkgs.brightnessctl} -e4 -n2 set 5%-" {
              locked = true;
              repeating = true;
            })
          ]
          ++ lib.optionals config.modules.desktop.tools.ocr.enable [
            # Region OCR
            (mkExec "SUPER + CTRL + PRINT" "${getExe config.modules.desktop.tools.ocr.package}")
          ]
          ++ lib.optionals config.modules.desktop.tools.satty.enable [
            # Annotated & redacted region screenshot (satty)
            (mkExec "SUPER + SHIFT + PRINT" "${getExe config.modules.desktop.tools.satty.package}")
          ]
          ++ lib.optionals config.modules.desktop.tools.screen-recorder.enable [
            # Lightweight GPU screen recording toggle
            (mkExec "ALT + PRINT" "${getExe config.modules.desktop.tools.screen-recorder.package}")
          ];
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
