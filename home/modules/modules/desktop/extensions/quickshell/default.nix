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

  hasComponent = comp: lib.any (w: w.component == comp) enabledWidgets;
  widgetsOf = comp: lib.filter (w: w.component == comp) enabledWidgets;
  hasConflictingSettings = comp: key: let
    vals = lib.unique (map (w: w.settings.${key} or null) (widgetsOf comp));
  in
    lib.length vals > 1;

  dunstRunsOnNiri =
    config.services.dunst.enable
    && !lib.elem "!XDG_CURRENT_DESKTOP=niri" (
      lib.toList (config.systemd.user.services.dunst.Unit.ConditionEnvironment or [])
    );

  needsSystemStats = hasComponent "system-monitors" || hasComponent "network";
  needsSystemMonitors = hasComponent "system-monitors";
  needsBacklight = hasComponent "backlight" || cfg.osd.enable;
  needsBusctl = hasComponent "gamemode" || hasComponent "battery" || cfg.notifications.enable;
  needsAudio = hasComponent "audio";
  needsPrinter = hasComponent "printer";
  needsAiUsage = hasComponent "ai-usage";

  systemStatsCmd = pkgs.writeShellApplication {
    name = "quickshell-system-stats";
    runtimeInputs = [
      pkgs.python3
      pkgs.iproute2
      pkgs.wirelesstools
    ];
    text = ''
      exec ${lib.getExe pkgs.python3} ${./scripts/system-stats.py} "$@"
    '';
  };

  printerPython = pkgs.python3.withPackages (ps: [ps.pycups]);
  printerStatusCmd = pkgs.writeShellScript "quickshell-printer-status" ''
    exec ${lib.getExe printerPython} ${./scripts/printer-status.py} "$@"
  '';

  aiUsageCmd = pkgs.writeShellScript "quickshell-ai-usage" ''
    exec ${lib.getExe pkgs.python3} ${./scripts/ai-usage.py} "$@"
  '';

  aiUsageTuiCmd = pkgs.writeShellScript "quickshell-tokscale-tui" ''
    exec ${lib.getExe pkgs.ghostty} --class=org.my.tokscale -e tokscale tui
  '';

  # Wrap each multi-argument action in a single store-path executable so systemd
  # Environment= lines never contain spaces that would be word-split.
  mkBtopLauncher = name: sortBy: let
    inner = pkgs.writeShellScript "quickshell-btop-${name}-inner" ''
      tmpconf="$(mktemp)"
      trap 'rm -f "$tmpconf"' EXIT
      if [ -f "$HOME/.config/btop/btop.conf" ]; then
        grep -vE '^[[:space:]]*(proc_sorting|proc_reversed)[[:space:]]*=' "$HOME/.config/btop/btop.conf" > "$tmpconf" || true
      fi
      printf 'proc_sorting = "%s"\nproc_reversed = False\n' ${lib.escapeShellArg sortBy} >> "$tmpconf"
      # Run without exec so the EXIT trap cleans up tmpconf when btop exits.
      ${lib.getExe pkgs.btop} -c "$tmpconf"
    '';
  in
    pkgs.writeShellScript "quickshell-btop-${name}" ''
      exec ${lib.getExe pkgs.ghostty} --class=org.my.btop -e ${inner}
    '';

  btopCpuCmd = mkBtopLauncher "cpu" "cpu lazy";
  btopMemCmd = mkBtopLauncher "memory" "memory";
  fileManagerCmd = lib.getExe pkgs.thunar;
  mixerCmd = lib.getExe pkgs.pwvucontrol;
  brightnessctlBin = lib.getExe pkgs.brightnessctl;
  udevadmBin = lib.getExe' pkgs.systemd "udevadm";
  gdbusBin = lib.getExe' pkgs.glib "gdbus";
  qsBin = lib.getExe' cfg.package "qs";
  busctlBin = lib.getExe' pkgs.systemd "busctl";
  cupsOpenCmd = pkgs.writeShellScript "quickshell-cups-open" (
    if config.programs.firefox.enable
    then ''exec ${lib.getExe config.programs.firefox.finalPackage} --new-window http://localhost:631/jobs/''
    else ''exec ${lib.getExe' pkgs.xdg-utils "xdg-open"} http://localhost:631/jobs/''
  );

  manifestData = {
    version = 1;
    notifications = {
      inherit (cfg.notifications) enable;
    };
    osd = {
      inherit (cfg.osd) enable;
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
    mkdir -p "$out/scripts"
    cp -r ${./shell}/* "$out/"
    cp -r ${./scripts}/* "$out/scripts/"
    ln -s ${manifestFile} "$out/manifest.json"
    ln -s ${themeFile} "$out/theme.json"
  '';

  helperEnv =
    [
      "QUICKSHELL_MANIFEST_PATH=${manifestFile}"
      "QUICKSHELL_THEME_PATH=${themeFile}"
    ]
    ++ lib.optional needsSystemStats "QUICKSHELL_SYSTEM_STATS_CMD=${lib.getExe systemStatsCmd}"
    ++ lib.optional needsBacklight "QUICKSHELL_BRIGHTNESSCTL_BIN=${brightnessctlBin}"
    ++ lib.optional cfg.osd.enable "QUICKSHELL_UDEVADM_BIN=${udevadmBin}"
    ++ lib.optional cfg.notifications.enable "QUICKSHELL_GDBUS_BIN=${gdbusBin}"
    ++ lib.optional needsBusctl "QUICKSHELL_BUSCTL_BIN=${busctlBin}"
    ++ lib.optionals needsSystemMonitors [
      "QUICKSHELL_BTOP_CPU_CMD=${btopCpuCmd}"
      "QUICKSHELL_BTOP_MEM_CMD=${btopMemCmd}"
      "QUICKSHELL_FILE_MANAGER_CMD=${fileManagerCmd}"
    ]
    ++ lib.optional needsAudio "QUICKSHELL_MIXER_CMD=${mixerCmd}"
    ++ lib.optionals needsPrinter [
      "QUICKSHELL_PRINTER_STATUS_CMD=${printerStatusCmd}"
      "QUICKSHELL_CUPS_OPEN_CMD=${cupsOpenCmd}"
    ]
    ++ lib.optionals needsAiUsage [
      "QUICKSHELL_AI_USAGE_CMD=${aiUsageCmd}"
      "QUICKSHELL_AI_USAGE_TUI_CMD=${aiUsageTuiCmd}"
    ];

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
      ${lib.optionalString needsSystemStats ''export QUICKSHELL_SYSTEM_STATS_CMD="${lib.getExe systemStatsCmd}"''}
      ${lib.optionalString needsBacklight ''export QUICKSHELL_BRIGHTNESSCTL_BIN="${brightnessctlBin}"''}
      ${lib.optionalString cfg.notifications.enable ''export QUICKSHELL_GDBUS_BIN="${gdbusBin}"''}
      ${lib.optionalString cfg.osd.enable ''export QUICKSHELL_UDEVADM_BIN="${udevadmBin}"''}
      ${lib.optionalString needsBusctl ''export QUICKSHELL_BUSCTL_BIN="${busctlBin}"''}
      ${lib.optionalString needsSystemMonitors ''
        export QUICKSHELL_BTOP_CPU_CMD="${btopCpuCmd}"
        export QUICKSHELL_BTOP_MEM_CMD="${btopMemCmd}"
        export QUICKSHELL_FILE_MANAGER_CMD="${fileManagerCmd}"
      ''}
      ${lib.optionalString needsAudio ''export QUICKSHELL_MIXER_CMD="${mixerCmd}"''}
      ${lib.optionalString needsPrinter ''
        export QUICKSHELL_PRINTER_STATUS_CMD="${printerStatusCmd}"
        export QUICKSHELL_CUPS_OPEN_CMD="${cupsOpenCmd}"
      ''}
      ${lib.optionalString needsAiUsage ''
        export QUICKSHELL_AI_USAGE_CMD="${aiUsageCmd}"
        export QUICKSHELL_AI_USAGE_TUI_CMD="${aiUsageTuiCmd}"
      ''}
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

    notifications.enable = mkEnableOption "Quickshell notification toasts, Notification Center and bell widget (requires Dunst to be disabled or kept off Niri)";

    osd.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to show on-screen displays for volume, microphone mute, brightness and desktop toggles.";
    };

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
    assertions = [
      {
        assertion = !(cfg.notifications.enable && dunstRunsOnNiri);
        message = "modules.desktop.extensions.quickshell.notifications and Dunst cannot both own org.freedesktop.Notifications under Niri; disable one or add \"niri\" to modules.desktop.extensions.dunst.skipDesktops.";
      }
      {
        assertion = !(hasConflictingSettings "printer" "name");
        message = "modules.desktop.extensions.quickshell: multiple enabled printer widgets cannot specify different settings.name values.";
      }
      {
        assertion = !(hasConflictingSettings "system-monitors" "diskPath");
        message = "modules.desktop.extensions.quickshell: multiple enabled system-monitors widgets cannot specify different settings.diskPath values.";
      }
      {
        assertion = !(hasConflictingSettings "media" "player") && !(hasConflictingSettings "media" "ignoredPlayers");
        message = "modules.desktop.extensions.quickshell: multiple enabled media widgets cannot specify conflicting player or ignoredPlayers settings.";
      }
      {
        assertion = !(hasConflictingSettings "ai-usage" "intervalSeconds");
        message = "modules.desktop.extensions.quickshell: multiple enabled ai-usage widgets cannot specify conflicting intervalSeconds settings.";
      }
      {
        assertion = !(hasConflictingSettings "desktop-toggles" "command");
        message = "modules.desktop.extensions.quickshell: multiple enabled desktop-toggles widgets cannot specify conflicting command settings.";
      }
      {
        assertion = !(hasConflictingSettings "recording" "command");
        message = "modules.desktop.extensions.quickshell: multiple enabled recording widgets cannot specify conflicting command settings.";
      }
    ];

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

      system-monitors = {
        enable = mkDefault true;
        section = mkDefault "center";
        order = mkDefault 10;
        component = mkDefault "system-monitors";
        settings = mkDefault {
          showCpu = true;
          showMemory = true;
          showDisk = true;
          showTemperature = true;
          tempCriticalThreshold = 80;
          diskPath = "/";
        };
      };

      tray = {
        enable = mkDefault true;
        section = mkDefault "center";
        order = mkDefault 50;
        component = mkDefault "tray";
        settings = mkDefault {
          iconSize = 18;
          spacing = 8;
        };
      };

      gamemode = {
        enable = mkDefault true;
        section = mkDefault "center";
        order = mkDefault 60;
        component = mkDefault "gamemode";
        settings = mkDefault {};
      };

      media = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 10;
        component = mkDefault "media";
        settings = mkDefault {
          maxWidth = 220;
          player = "";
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

      backlight = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 30;
        component = mkDefault "backlight";
        settings = mkDefault {
          step = 5;
        };
      };

      ai-usage = {
        enable = mkDefault false;
        section = mkDefault "right";
        order = mkDefault 40;
        component = mkDefault "ai-usage";
        settings = mkDefault {
          intervalSeconds = 300;
        };
      };

      network = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 50;
        component = mkDefault "network";
        settings = mkDefault {};
      };

      printer = {
        enable = mkDefault false;
        section = mkDefault "right";
        order = mkDefault 60;
        component = mkDefault "printer";
        settings = mkDefault {
          name = "";
        };
      };

      battery = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 70;
        component = mkDefault "battery";
        settings = mkDefault {
          warningThreshold = 30;
          criticalThreshold = 10;
        };
      };

      notifications = {
        enable = mkDefault cfg.notifications.enable;
        section = mkDefault "right";
        order = mkDefault 80;
        component = mkDefault "notifications";
        settings = mkDefault {};
      };

      clock = {
        enable = mkDefault true;
        section = mkDefault "right";
        order = mkDefault 90;
        component = mkDefault "clock";
        settings = mkDefault {
          showSeconds = true;
          showUtc = true;
        };
      };
    };

    modules.desktop.window-managers.niri.keybindings = mkIf cfg.notifications.enable {
      "Mod+Ctrl+Space" = {
        title = "Dismiss All Notifications";
        category = "Notifications";
        action.spawn = [qsBin "ipc" "call" "notifications" "dismissAll"];
      };
      "Mod+Ctrl+Grave" = {
        title = "Recall Last Notification";
        category = "Notifications";
        action.spawn = [qsBin "ipc" "call" "notifications" "recall"];
      };
      "Mod+Ctrl+N" = {
        title = "Notification Center";
        category = "Notifications";
        action.spawn = [qsBin "ipc" "call" "notifications" "toggleCenter"];
      };
    };

    home.packages = [quickshellDev];

    programs.quickshell = {
      enable = true;
      inherit (cfg) package;
      # `qs ipc call` without `--config` only finds a config named "default".
      activeConfig = "default";
      configs.default = shellConfigDir;
      systemd = {
        enable = cfg.systemd.enable;
        target = "graphical-session.target";
      };
    };

    systemd.user.services.quickshell = mkIf cfg.systemd.enable {
      Unit.ConditionEnvironment = "XDG_CURRENT_DESKTOP=niri";
      # The shell is loaded through a stable symlink, so a switch would not restart it.
      Unit.X-Restart-Triggers = ["${shellConfigDir}"];
      Service.Environment = helperEnv;
    };
  };
}
