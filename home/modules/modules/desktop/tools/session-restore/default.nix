{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;

  cfg = config.modules.desktop.tools.session-restore;

  compositorCondition = {
    niri = "XDG_CURRENT_DESKTOP=niri";
    hyprland = "XDG_CURRENT_DESKTOP=Hyprland";
  };

  settings =
    {
      compositor =
        if builtins.length cfg.compositors == 1
        then builtins.head cfg.compositors
        else "auto";
      inherit (cfg) promptOnLogin firefoxIdentity;
      excludeAppIds = lib.unique cfg.excludeAppIds;
    }
    // lib.optionalAttrs (cfg.promptCommand != null) {inherit (cfg) promptCommand;};

  # The daemon launches restored apps with this PATH, so the user's profile
  # directories must stay in front of the tools the daemon itself needs.
  servicePath = lib.concatStringsSep ":" ([
      "/run/wrappers/bin"
      "/etc/profiles/per-user/%u/bin"
      "%h/.nix-profile/bin"
      "/run/current-system/sw/bin"
    ]
    ++ [
      (lib.makeBinPath ([pkgs.systemd pkgs.libnotify]
          ++ lib.optional (cfg.promptOnLogin && cfg.promptCommand == null) pkgs.zenity))
    ]);
in {
  options.modules.desktop.tools.session-restore = {
    enable = mkEnableOption "automatic desktop session restore for Niri and Hyprland";

    package = mkOption {
      type = types.package;
      default = my-packages.desktop-session-restore;
      description = "desktop-session-restore package providing the daemon and CLI.";
    };

    compositors = mkOption {
      type = types.nonEmptyListOf (types.enum ["niri" "hyprland"]);
      default = ["niri" "hyprland"];
      description = ''
        Compositors the user service may run under. The unit is skipped in any
        other session, and a single entry pins the daemon backend.
      '';
    };

    promptOnLogin = mkOption {
      type = types.bool;
      default = false;
      description = "Show a confirmation popup before restoring the layout at login.";
    };

    promptCommand = mkOption {
      type = types.nullOr (types.listOf types.str);
      default = null;
      description = ''
        Command run for the login confirmation, exiting 0 to restore. The
        placeholders {message}, {count} and {topology} are substituted. When
        null, zenity is used.
      '';
    };

    excludeAppIds = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["waybar" "rofi"];
      description = ''
        Application IDs (case-insensitive, globs allowed) never saved or restored.
        Lists from several modules are concatenated, so bars, overlays and
        scratchpads can register themselves.
      '';
    };

    firefoxIdentity = mkEnableOption "durable Firefox window identity (registers the Firefox extension and native messaging host)";
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    xdg.configFile."desktop-session-restore/config.json".text = builtins.toJSON settings;

    modules.desktop.browsers.session-restore-identity.enable = mkIf cfg.firefoxIdentity true;

    systemd.user.services.desktop-session-restore = {
      Unit = {
        Description = "Desktop session restore daemon";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
        ConditionEnvironment = ["WAYLAND_DISPLAY"] ++ lib.optional (builtins.length cfg.compositors == 1) compositorCondition.${builtins.head cfg.compositors};
      };
      Service = {
        ExecStart = "${lib.getExe cfg.package} daemon";
        # Restored apps share the daemon's cgroup and must outlive a restart.
        KillMode = "process";
        Restart = "on-failure";
        RestartSec = 5;
        Environment = ["PATH=${servicePath}"];
      };
      # Stops with the graphical session, before the compositor closes windows
      # at logout, so the last good checkpoint is not overwritten with fewer windows.
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
