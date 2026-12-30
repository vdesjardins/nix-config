{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkDefault mkEnableOption mkIf mkOption types;

  cfg = config.modules.desktop.extensions.quickshell;

  widgetSubmodule = types.submodule ({name, ...}: {
    options = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Whether to include this widget in the bar manifest.";
      };

      section = mkOption {
        type = types.enum ["left" "center" "right"];
        description = "Bar section that hosts this widget.";
      };

      order = mkOption {
        type = types.int;
        default = 50;
        description = "Sort order within the section (lower renders first).";
      };

      component = mkOption {
        type = types.either types.str types.path;
        default = name;
        description = "Built-in widget name or Nix-store path to a custom QML component.";
      };

      settings = mkOption {
        type = types.attrsOf types.anything;
        default = {};
        description = "JSON-serializable settings passed to the widget.";
      };
    };
  });

  enabledWidgets = lib.sort (a: b:
    if a.order != b.order
    then a.order < b.order
    else a.id < b.id) (
    lib.mapAttrsToList (id: widget: {
      inherit id;
      inherit (widget) section order settings;
      component = toString widget.component;
    }) (lib.filterAttrs (_: widget: widget.enable) cfg.bar.widgets)
  );

  manifestData = {
    version = 1;
    notifications = {
      inherit (cfg.notifications) enable;
    };
    bar = {
      inherit (cfg.bar) position style height exclusiveZone;
    };
    widgets = enabledWidgets;
  };

  themeData = {
    inherit (cfg.theme) name fontFamily fontSize iconSize radius spacing overrideFile colors;
  };

  manifestFile = pkgs.writeText "quickshell-manifest.json" (builtins.toJSON manifestData);
  themeFile = pkgs.writeText "quickshell-theme.json" (builtins.toJSON themeData);

  shellConfigDir = pkgs.runCommandLocal "quickshell-shell-config" {} ''
    mkdir -p "$out"
    cp -r ${./shell}/* "$out/"
    ln -s ${manifestFile} "$out/manifest.json"
    ln -s ${themeFile} "$out/theme.json"
  '';

  quickshellDev = pkgs.writeShellApplication {
    name = "quickshell-dev";
    runtimeInputs = [
      cfg.package
      pkgs.jq
    ];
    text = ''
      export QUICKSHELL_BIN="${lib.getExe cfg.package}"
      export QUICKSHELL_DEFAULT_MANIFEST="${manifestFile}"
      export QUICKSHELL_DEFAULT_THEME="${themeFile}"
      export QUICKSHELL_DEFAULT_SOURCE="${
        if cfg.dev.sourceDir != null
        then cfg.dev.sourceDir
        else ""
      }"
      exec ${pkgs.bash}/bin/bash ${./dev-shell.sh} "$@"
    '';
  };
in {
  options.modules.desktop.extensions.quickshell = {
    enable = mkEnableOption "Quickshell Niri desktop shell";

    package = mkOption {
      type = types.package;
      default = pkgs.quickshell;
      defaultText = lib.literalExpression "pkgs.quickshell";
      description = "Quickshell package to install and run.";
    };

    systemd.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable the Niri-gated Quickshell systemd user service.";
    };

    notifications.enable = mkEnableOption "Quickshell notification server (keep disabled while Dunst owns org.freedesktop.Notifications)";

    bar = {
      position = mkOption {
        type = types.enum ["bottom" "top"];
        default = "bottom";
        description = "Screen edge for the bar; set to \"top\" to prototype side-by-side above a bottom Waybar.";
      };

      style = mkOption {
        type = types.enum ["island" "glassy" "opaque"];
        default = "island";
        description = "Surface style for bar pills and popovers.";
      };

      height = mkOption {
        type = types.ints.positive;
        default = 52;
        description = "Bar height in logical pixels.";
      };

      exclusiveZone = mkOption {
        type = types.bool;
        default = true;
        description = "Whether the bar reserves layer-shell exclusive space.";
      };

      widgets = mkOption {
        type = types.attrsOf widgetSubmodule;
        default = {};
        description = "Declarative widget registrations compiled into manifest.json.";
      };
    };

    theme = {
      name = mkOption {
        type = types.str;
        default = "tokyo-night";
        description = "Active theme identifier.";
      };

      fontFamily = mkOption {
        type = types.str;
        default = "mononoki Nerd Font";
        description = "Primary UI and icon font family.";
      };

      fontSize = mkOption {
        type = types.ints.positive;
        default = 14;
        description = "Base label font size in pixels.";
      };

      iconSize = mkOption {
        type = types.ints.positive;
        default = 16;
        description = "Base icon font size in pixels.";
      };

      radius = mkOption {
        type = types.ints.unsigned;
        default = 10;
        description = "Default corner radius for pills and popovers.";
      };

      spacing = mkOption {
        type = types.ints.unsigned;
        default = 8;
        description = "Default spacing between bar islands and controls.";
      };

      overrideFile = mkOption {
        type = types.str;
        default = "${config.xdg.stateHome}/quickshell-shell/theme.json";
        defaultText = lib.literalExpression ''"''${config.xdg.stateHome}/quickshell-shell/theme.json"'';
        description = "Optional writable JSON file that overrides Nix-generated theme tokens at runtime.";
      };

      colors = {
        background = mkOption {
          type = types.str;
          default = "#1a1b26";
          description = "Deep background color.";
        };
        surface = mkOption {
          type = types.str;
          default = "#24283b";
          description = "Primary pill and popover surface color.";
        };
        surfaceElevated = mkOption {
          type = types.str;
          default = "#292e42";
          description = "Elevated card surface inside popovers.";
        };
        surfaceHover = mkOption {
          type = types.str;
          default = "#3b4261";
          description = "Hover highlight surface color.";
        };
        border = mkOption {
          type = types.str;
          default = "#3b4261";
          description = "Subtle border stroke color.";
        };
        text = mkOption {
          type = types.str;
          default = "#c0caf5";
          description = "Primary foreground text color.";
        };
        textMuted = mkOption {
          type = types.str;
          default = "#565f89";
          description = "Secondary or inactive text color.";
        };
        accent = mkOption {
          type = types.str;
          default = "#7aa2f7";
          description = "Primary accent color (focused workspace, active slider).";
        };
        accentSecondary = mkOption {
          type = types.str;
          default = "#7dcfff";
          description = "Secondary cyan accent color.";
        };
        accentTertiary = mkOption {
          type = types.str;
          default = "#bb9af7";
          description = "Tertiary purple accent color.";
        };
        success = mkOption {
          type = types.str;
          default = "#9ece6a";
          description = "Success/positive status color.";
        };
        warning = mkOption {
          type = types.str;
          default = "#e0af68";
          description = "Warning/media/audio accent color.";
        };
        danger = mkOption {
          type = types.str;
          default = "#f7768e";
          description = "Error/muted/critical color.";
        };
        urgent = mkOption {
          type = types.str;
          default = "#db4b4b";
          description = "Urgent/recording indicator color.";
        };
        onAccent = mkOption {
          type = types.str;
          default = "#1a1b26";
          description = "Foreground color drawn on top of accent fills.";
        };
      };
    };

    dev.sourceDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional local worktree shell/ directory used by quickshell-dev for hot-reload prototyping.";
    };
  };

  config = mkIf cfg.enable {
    modules.desktop.extensions.quickshell.bar.widgets = {
      workspaces = {
        enable = mkDefault true;
        section = mkDefault "left";
        order = mkDefault 10;
        component = mkDefault "workspaces";
        settings = mkDefault {
          displayCondition = "keep-named";
          ignoreWorkspaces = ["scratchpad"];
          icons = {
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
      };

      active-window = {
        enable = mkDefault true;
        section = mkDefault "left";
        order = mkDefault 20;
        component = mkDefault "active-window";
        settings = mkDefault {
          maxWidth = 260;
        };
      };

      media = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 10;
        component = mkDefault "media";
        settings = mkDefault {
          maxWidth = 220;
          ignoredPlayers = [];
        };
      };

      audio = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 20;
        component = mkDefault "audio";
        settings = mkDefault {
          step = 0.05;
          maxVolume = 1.5;
        };
      };

      clock = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 90;
        component = mkDefault "clock";
        settings = mkDefault {
          showUtc = true;
        };
      };
    };

    home.packages = [quickshellDev];

    programs.quickshell = {
      enable = true;
      inherit (cfg) package;
      activeConfig = "shell";
      configs.shell = shellConfigDir;
      systemd = {
        enable = cfg.systemd.enable;
        target = "graphical-session.target";
      };
    };

    systemd.user.services.quickshell = mkIf cfg.systemd.enable {
      Unit.ConditionEnvironment = "XDG_CURRENT_DESKTOP=niri";
      Service.Environment = [
        "QUICKSHELL_MANIFEST_PATH=${manifestFile}"
        "QUICKSHELL_THEME_PATH=${themeFile}"
      ];
    };
  };
}
