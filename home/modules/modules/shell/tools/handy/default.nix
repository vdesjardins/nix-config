{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.shell.tools.handy;

  # Helper script for push-to-talk on Wayland
  handy-push-to-talk = pkgs.writeShellScriptBin "handy-push-to-talk" ''
    case "$1" in
      --start)
        # Check if handy process is running
        if ! ${pkgs.procps}/bin/pkill -0 -n -x handy 2>/dev/null; then
          ${pkgs.libnotify}/bin/notify-send -u critical "Handy" "Handy process not running"
          exit 1
        fi
        # Send USR2 signal to toggle recording ON
        ${pkgs.procps}/bin/pkill -USR2 -n -x handy
        ;;
      --stop)
        # Check if handy process is running
        if ! ${pkgs.procps}/bin/pkill -0 -n -x handy 2>/dev/null; then
          ${pkgs.libnotify}/bin/notify-send -u critical "Handy" "Handy process not running"
          exit 1
        fi
        # Send USR2 signal to toggle recording OFF and transcribe
        ${pkgs.procps}/bin/pkill -USR2 -n -x handy
        ;;
      *)
        echo "Usage: $0 [--start|--stop]"
        exit 1
        ;;
    esac
  '';
in {
  options.modules.shell.tools.handy = {
    enable = mkEnableOption "handy - offline speech-to-text application";

    keyboard-shortcut = mkOption {
      type = types.str;
      default = "Alt+Shift+H";
      description = "Default keyboard shortcut to trigger transcription";
    };

    wayland = {
      enable = mkEnableOption "Wayland push-to-talk support (requires Hyprland)";

      key-binding = mkOption {
        type = types.str;
        default = "SUPER + ALT + CTRL + T";
        description = "Hyprland keybinding for push-to-talk (format: MOD1 + MOD2 + MOD3 + key)";
      };

      auto-start =
        mkEnableOption "Auto-start handy via Hyprland on startup"
        // {
          default = true;
        };
    };
  };

  config = mkIf cfg.enable {
    home.packages =
      [
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.handy
      ]
      ++ (lib.optionals pkgs.stdenv.hostPlatform.isLinux [
        # Text input tools for Linux - required for pasting transcribed text
        # wtype is preferred for Wayland, xdotool for X11, dotool for both
        pkgs.wtype
        pkgs.dotool
      ])
      ++ (lib.optionals cfg.wayland.enable [
        # Push-to-talk helper script and notification support
        handy-push-to-talk
        pkgs.libnotify
      ]);

    # Hyprland integration for Wayland push-to-talk
    wayland.windowManager.hyprland.settings = mkIf (cfg.wayland.enable && pkgs.stdenv.hostPlatform.isLinux) {
      # Auto-start handy daemon on Hyprland startup
      on = lib.optionals cfg.wayland.auto-start [
        {
          _args = [
            "hyprland.start"
            (lib.generators.mkLuaInline ''
              function()
                hl.exec_cmd("handy")
              end'')
          ];
        }
      ];
    };

    # Keybindings for push-to-talk press and release
    modules.desktop.window-managers.hyprland.keybindings = {
      "${cfg.wayland.key-binding}" = {
        title = "Handy Push-to-Talk";
        category = "Voice";
        keywords = ["handy" "dictation" "voice" "ptt"];
        exec = "${handy-push-to-talk}/bin/handy-push-to-talk --start";
      };
      "${cfg.wayland.key-binding}:release" = {
        key = cfg.wayland.key-binding;
        title = "Handy Push-to-Talk (Release)";
        category = "Voice";
        hidden = true;
        opts = {release = true;};
        exec = "${handy-push-to-talk}/bin/handy-push-to-talk --stop";
      };
    };
  };
}
