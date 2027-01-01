{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) bool int str attrsOf listOf either;

  cfg = config.modules.desktop.extensions.dunst;
  # Fix Dunst 1.13.2 Wayland layer-surface wedge when a compositor clamps
  # requested height (e.g. Niri/Smithay) or when hiding while dirty/waiting on
  # a frame callback.
  dunstPkg = pkgs.dunst.overrideAttrs (old: {
    patches = (old.patches or []) ++ [./wayland-layer-teardown.patch];
  });
  dunstctl = lib.getExe' dunstPkg "dunstctl";
in {
  options.modules.desktop.extensions.dunst = {
    enable = mkEnableOption "dunst notifications";

    skipDesktops = mkOption {
      type = lib.types.listOf str;
      default = [];
      example = ["niri"];
      description = "XDG_CURRENT_DESKTOP values where dunst.service does not start; listing niri also drops the niri keybindings.";
    };

    font = mkOption {
      type = str;
    };

    settings = mkOption {
      type = attrsOf (attrsOf (either str (either bool (either int (listOf str)))));
    };
  };

  config = mkIf cfg.enable {
    modules.desktop.window-managers = let
      closeTitle = "Dismiss All Notifications";
      historyTitle = "Recall Last Notification";
      bind = title: {
        inherit title;
        category = "Notifications";
      };
    in {
      niri.keybindings = mkIf (!lib.elem "niri" cfg.skipDesktops) {
        "Mod+Ctrl+Space" = bind closeTitle // {action.spawn = [dunstctl "close-all"];};
        "Mod+Ctrl+Grave" = bind historyTitle // {action.spawn = [dunstctl "history-pop"];};
      };
      hyprland.keybindings = {
        "SUPER + CTRL + space" = bind closeTitle // {exec = "${dunstctl} close-all";};
        "SUPER + CTRL + grave" = bind historyTitle // {exec = "${dunstctl} history-pop";};
      };
    };

    systemd.user.services.dunst = mkIf (cfg.skipDesktops != []) {
      Unit.ConditionEnvironment = map (desktop: "!XDG_CURRENT_DESKTOP=${desktop}") cfg.skipDesktops;
    };

    services.dunst = {
      inherit (cfg) enable;
      package = dunstPkg;

      iconTheme = {
        package = pkgs.papirus-icon-theme;
        name = "Papirus";
      };

      settings =
        {
          global = {
            inherit (cfg) font;

            monitor = 0;
            follow = "mouse";

            width = 300;
            height = "(0, 300)";

            origin = "bottom-right";
            offset = "(10, 30)";
            scale = 0;
            notification_limit = 5;
            progress_bar = "true";

            progress_bar_height = 10;
            progress_bar_frame_width = 1;
            progress_bar_min_width = 150;
            progress_bar_max_width = 300;

            indicate_hidden = "yes";

            transparency = 15;

            separator_height = 1;

            padding = 8;
            horizontal_padding = 10;
            text_icon_padding = 0;

            frame_width = 2;
            separator_color = "frame";

            sort = "yes";

            # Keep timed notifications expiring even while the session is idle.
            idle_threshold = 0;

            line_height = 0;

            markup = "full";

            format = "<b>%s %p</b>\\n%b";

            alignment = "left";
            vertical_alignment = "center";

            show_age_threshold = 60;

            ellipsize = "middle";

            ignore_newline = "no";

            stack_duplicates = "true";

            hide_duplicate_count = "false";

            show_indicators = "yes";

            ### Icons ###
            icon_position = "left";
            min_icon_size = 32;
            max_icon_size = 64;
            # Paths to default icons.
            # icon_path = /usr/share/icons/gnome/16x16/status/:/usr/share/icons/gnome/16x16/devices/

            ### History ###
            sticky_history = "yes";
            history_length = 20;

            ### Misc/Advanced ###
            dmenu = "rofi -dmenu -p Dunst";
            browser = "xdg-open";

            always_run_script = "true";
            title = "Dunst";
            class = "Dunst";
            corner_radius = 10;
            ignore_dbusclose = "false";
            force_xinerama = "false";

            ### mouse
            mouse_left_click = "close_current";
            mouse_middle_click = "do_action, close_current";
            mouse_right_click = "close_all";

            ### Shortcuts
            close = "ctrl+space";
            close_all = "ctrl+shift+space";
            history = "ctrl+grave";
            context = "ctrl+shift+period";
          };

          experimental = {
            per_monitor_dpi = "false";
          };
        }
        // cfg.settings;
    };
  };
}
