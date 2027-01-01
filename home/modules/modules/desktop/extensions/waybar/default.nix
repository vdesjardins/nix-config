{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) str;

  cfg = config.modules.desktop.extensions.waybar;
  wpctl = lib.getExe' pkgs.wireplumber "wpctl";
  pwvucontrol = lib.getExe pkgs.pwvucontrol;
  mkBtopCommand = name: sortBy: let
    launcher = pkgs.writeShellScript "waybar-btop-${name}" ''
      tmpconf="$(mktemp)"
      trap 'rm -f "$tmpconf"' EXIT
      if [ -f "$HOME/.config/btop/btop.conf" ]; then
        grep -vE '^[[:space:]]*(proc_sorting|proc_reversed)[[:space:]]*=' "$HOME/.config/btop/btop.conf" > "$tmpconf" || true
      fi
      printf 'proc_sorting = "%s"\nproc_reversed = False\n' ${lib.escapeShellArg sortBy} >> "$tmpconf"
      exec ${lib.getExe pkgs.btop} -c "$tmpconf"
    '';
  in "${lib.getExe pkgs.ghostty} --class=org.my.btop -e ${launcher}";
  btopCpuCommand = mkBtopCommand "cpu" "cpu lazy";
  btopMemCommand = mkBtopCommand "memory" "memory";
  thunar = lib.getExe pkgs.thunar;
  printerPython = pkgs.python3.withPackages (ps: [ps.pycups]);
  printerStatus = pkgs.writeShellScript "waybar-printer-status" ''
    exec ${lib.getExe printerPython} ${./printer-status.py} ${lib.escapeShellArg cfg.printer.name}
  '';
  aiUsageStatus = pkgs.writeShellScript "waybar-ai-usage" ''
    exec ${lib.getExe pkgs.python3} ${./ai-usage.py}
  '';
  aiUsagePopoverPython = pkgs.python3.withPackages (ps: [ps.pygobject3]);
  aiUsagePopoverTypelibPath = lib.makeSearchPathOutput "out" "lib/girepository-1.0" [
    pkgs.gtk3
    pkgs.gtk-layer-shell
    pkgs.pango
    pkgs.gdk-pixbuf
    pkgs.atk
    pkgs.harfbuzz
    pkgs.gobject-introspection
  ];
  aiUsageTokscaleCmd = "${lib.getExe pkgs.ghostty} --class=org.my.tokscale -e tokscale tui";
  aiUsagePopover = pkgs.writeShellScript "waybar-ai-usage-popover" ''
    export AI_USAGE_SCRIPT=${./ai-usage.py}
    export GI_TYPELIB_PATH="${aiUsagePopoverTypelibPath}''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
    export LD_PRELOAD="${pkgs.gtk-layer-shell}/lib/libgtk-layer-shell.so''${LD_PRELOAD:+:$LD_PRELOAD}"
    exec ${lib.getExe aiUsagePopoverPython} ${./ai-usage-popover.py} \
      --css ${./ai-usage-popover.css} \
      --font ${lib.escapeShellArg cfg.font} \
      --signal ${toString cfg.aiUsage.signal} \
      --tokscale-cmd ${lib.escapeShellArg aiUsageTokscaleCmd} \
      --pkill ${lib.escapeShellArg (lib.getExe' pkgs.procps "pkill")} \
      "$@"
  '';
in {
  options.modules.desktop.extensions.waybar = {
    enable = mkEnableOption "waybar";

    printer = {
      enable = mkEnableOption "local CUPS printer status and queued documents";
      name = mkOption {
        type = str;
        default = "";
        description = "CUPS queue name; an empty string uses the default printer";
      };
    };

    toggles = {
      enable = mkEnableOption "desktop toggle status indicators";
      command = mkOption {
        type = str;
        default = "desktop-toggle";
        description = "Command used to query and open desktop toggles";
      };
      signal = mkOption {
        type = lib.types.ints.positive;
        default = 8;
        description = "RTMIN+N signal number used to refresh the toggles indicator";
      };
    };

    recording = {
      enable = mkEnableOption "screen recording status indicator";
      command = mkOption {
        type = str;
        default = "screen-record-toggle";
        description = "Command used to query and stop screen recording";
      };
      signal = mkOption {
        type = lib.types.ints.positive;
        default = 9;
        description = "RTMIN+N signal number used to refresh the recording indicator";
      };
    };

    aiUsage = {
      enable = mkEnableOption "AI coding agent token usage and provider quota indicator";
      signal = mkOption {
        type = lib.types.ints.positive;
        default = 10;
        description = "RTMIN+N signal number used to refresh the AI usage indicator";
      };
    };

    music = {
      enable = mkEnableOption "current media and playback controls through MPRIS";
      player = mkOption {
        type = lib.types.str;
        default = "playerctld";
        description = "MPRIS player to follow; playerctld follows the active player across apps, while spotifyd restricts it to Spotifyd";
      };
      ignoredPlayers = mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Players to ignore when following playerctld, for example firefox";
      };
      maxLength = mkOption {
        type = lib.types.ints.positive;
        default = 30;
        description = "Maximum displayed width of the media label in characters";
      };
    };

    skipDesktops = mkOption {
      type = lib.types.listOf str;
      default = [];
      example = ["niri"];
      description = "XDG_CURRENT_DESKTOP values where waybar.service does not start.";
    };

    font = mkOption {
      type = str;
    };
  };

  config = mkIf cfg.enable {
    # Provides playerctld's D-Bus activation file for active-player selection.
    home.packages = lib.optional cfg.music.enable pkgs.playerctl;

    programs.waybar = {
      inherit (cfg) enable;

      systemd = {
        enable = true;
        targets = ["graphical-session.target"];
      };

      settings = {
        mainBar = {
          ipc = true;
          layer = "top";
          position = "bottom";
          height = 60;
          fixed-center = true;
          modules-left = ["sway/workspaces" "sway/mode" "hyprland/workspaces" "hyprland/mode" "niri/workspaces"];
          modules-center =
            ["cpu" "memory" "disk" "temperature"]
            ++ lib.optional cfg.toggles.enable "custom/toggles"
            ++ lib.optional cfg.recording.enable "custom/recording"
            ++ ["tray" "gamemode"];
          modules-right =
            lib.optional cfg.music.enable "mpris"
            ++ ["wireplumber" "wireplumber#source" "backlight"]
            ++ lib.optional cfg.aiUsage.enable "custom/ai-usage"
            ++ ["network"]
            ++ lib.optional cfg.printer.enable "custom/printer"
            ++ ["battery" "custom/date" "clock" "custom/utc"];

          mpris = mkIf cfg.music.enable {
            inherit (cfg.music) player;
            ignored-players = cfg.music.ignoredPlayers;
            max-length = cfg.music.maxLength;
            dynamic-len = cfg.music.maxLength;
            dynamic-order = ["artist" "title"];
            dynamic-importance-order = ["title" "artist"];
            format = "{player_icon} {status_icon} {dynamic}";
            tooltip-format = "{player}: {status}\n{artist} - {title}\nLeft: play/pause | Middle: previous | Right: next";
            player-icons = {
              default = "";
              spotifyd = "";
              spotify = "";
              firefox = "";
              vlc = "󰕼";
              mpv = "";
            };
            status-icons = {
              playing = "";
              paused = "";
              stopped = "";
            };
            # Native controls target the displayed player: left toggles playback,
            # middle goes to the previous track, and right goes to the next.
          };

          "custom/printer" = mkIf cfg.printer.enable {
            exec = toString printerStatus;
            return-type = "json";
            format = " {}";
            interval = 5;
            tooltip = true;
            on-click =
              if config.programs.firefox.enable
              then "${lib.getExe config.programs.firefox.finalPackage} --new-window http://localhost:631/jobs/"
              else "${lib.getExe' pkgs.xdg-utils "xdg-open"} http://localhost:631/jobs/";
          };

          "custom/toggles" = mkIf cfg.toggles.enable {
            exec = "${cfg.toggles.command} waybar";
            return-type = "json";
            interval = 30;
            signal = cfg.toggles.signal;
            tooltip = true;
            menu = "on-click";
            menu-file = "${./toggles-menu.xml}";
            menu-actions = {
              nightlight = "${cfg.toggles.command} nightlight toggle";
              dnd = "${cfg.toggles.command} dnd toggle";
              idle = "${cfg.toggles.command} idle toggle";
              zen = "${cfg.toggles.command} zen toggle";
            };
          };

          "custom/recording" = mkIf cfg.recording.enable {
            exec = "${cfg.recording.command} status";
            return-type = "json";
            interval = 1;
            signal = cfg.recording.signal;
            tooltip = true;
            on-click = "${cfg.recording.command} stop";
          };

          "custom/ai-usage" = mkIf cfg.aiUsage.enable {
            exec = toString aiUsageStatus;
            return-type = "json";
            interval = 300;
            signal = cfg.aiUsage.signal;
            tooltip = true;
            on-click = toString aiUsagePopover;
            on-click-right = "${lib.getExe' pkgs.procps "pkill"} -RTMIN+${toString cfg.aiUsage.signal} waybar";
          };

          "sway/workspaces" = {
            format = "{icon}";
            format-icons = {
              "1" = "󰋜";
              "2" = "";
              "3" = "";
              "4" = "";
              "5" = "";
              "7" = "";
              "8" = "";
              "9" = "";
              "10" = "";
              default = "";
            };
          };

          "hyprland/workspaces" = {
            format = "{icon}";
            format-icons = {
              "1" = "󰋜";
              "2" = "";
              "3" = "";
              "4" = "";
              "5" = "";
              "7" = "";
              "8" = "";
              "9" = "";
              "10" = "";
              default = "";
            };
          };

          "niri/workspaces" = {
            format = "{icon}";
            # Hides Niri's empty trailing workspace. `ignore-workspaces` cannot:
            # it matches unnamed workspaces by index, which is also a name here.
            display-condition = "keep-named";
            # The quake terminal's parking spot, toggled by keybind only.
            ignore-workspaces = ["scratchpad"];
            format-icons = {
              "1" = "󰋜";
              "2" = "";
              "3" = "";
              "4" = "";
              "5" = "";
              "6" = "";
              "7" = "";
              "8" = "";
              "9" = "";
              "10" = "";
              default = "";
            };
          };

          "sway/mode" = {
            format = "<span style=\"italic\">{}</span>";
          };

          "tray" = {
            icon-size = 24;
            spacing = 15;
          };

          "clock" = {
            format = "󰅐 {:%H:%M:%S}";
            format-alt = "{:%a %b %d, %Y}";
            interval = 1;
            tooltip-format = "{:%a %b %d, %Y | %H:%M:%S}";
          };

          "custom/utc" = {
            format = "UTC {}";
            "exec" = ''date -u +"%H"'';
            interval = 1;
          };

          "custom/date" = {
            "format" = "󰸗 {}";
            "interval" = 3600;
            "exec" = ''date +"%a %d"'';
          };

          "cpu" = {
            format = "{usage}% ";
            tooltip = false;
            on-click = btopCpuCommand;
          };

          "gamemode" = {
            "format" = "{glyph}";
            "format-alt" = "{glyph} {count}";
            "glyph" = "";
            "hide-not-running" = true;
            "use-icon" = true;
            "icon-name" = "input-gaming-symbolic";
            "icon-size" = 30;
            "icon-spacing" = 6;
            "tooltip" = true;
            "tooltip-format" = "Games running {count}";
          };

          "memory" = {
            format = "{}% ";
            on-click = btopMemCommand;
          };

          "disk" = {
            format = "{percentage_used}% ";
            on-click = thunar;
          };

          "temperature" = {
            critical-threshold = 80;
            format = "{temperatureC}°C {icon}";
            format-icons = ["" "" "" "" ""];
          };

          "backlight" = {
            format = "{percent}% ";
          };

          "battery" = {
            states = {
              warning = 30;
              critical = 10;
            };
            format = "{capacity}% {icon}";
            format-icons = ["" "" "" "" ""];
          };

          "network" = {
            format-wifi = " {signalStrength}%";
            format-ethernet = "";
            format-disconnected = "⚠";
            tooltip-format-wifi = "{essid} ({signalStrength}%)\n{ifname}: {ipaddr}/{cidr}";
            tooltip-format-ethernet = "{ifname}: {ipaddr}/{cidr}";
            tooltip-format-disconnected = "Disconnected";
          };

          "wireplumber" = {
            format = "{volume}% {icon}";
            format-muted = "󰖁";
            format-icons = ["" "" ""];
            max-volume = 100;
            on-click = "${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle";
            menu = "on-click-right";
            menu-file = "${./wireplumber-menu.xml}";
            menu-actions = {
              mute-sink = "${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle";
              mute-source = "${wpctl} set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
              vol-up = "${wpctl} set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+";
              vol-down = "${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 5%-";
              vol-25 = "${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 25%";
              vol-50 = "${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 50%";
              vol-75 = "${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 75%";
              vol-100 = "${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 100%";
              mixer = pwvucontrol;
            };
          };

          "wireplumber#source" = {
            node-type = "Audio/Source";
            format = "";
            format-muted = "";
            tooltip-format = "Mic: {volume}% ({node_name})";
            on-click = "${wpctl} set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
            on-click-right = pwvucontrol;
            scroll-step = 5;
          };
        };
      };

      style = ./style.css;
    };

    systemd.user.services.waybar = {
      Service.Restart = "on-failure";
      Service.RestartSec = "2s";
      # Upstream defines a plain string, which a list definition cannot extend.
      Unit.ConditionEnvironment = mkIf (cfg.skipDesktops != []) (lib.mkForce (
        ["WAYLAND_DISPLAY"]
        ++ map (desktop: "!XDG_CURRENT_DESKTOP=${desktop}") cfg.skipDesktops
      ));
    };

    wayland.windowManager.sway = {
      config.bars = [{command = "${pkgs.waybar}/bin/waybar";}];
    };
  };
}
