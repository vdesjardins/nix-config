{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption mkPackageOption types;

  cfg = config.modules.desktop.extensions.switchblade;

  setCommand = key: value:
    lib.escapeShellArgs [
      (lib.getExe cfg.package)
      "config"
      "set"
      key
      (
        if lib.isBool value
        then lib.boolToString value
        else toString value
      )
    ];
in {
  options.modules.desktop.extensions.switchblade = {
    enable = mkEnableOption "the Switchblade launcher";
    package = mkPackageOption my-packages "switchblade" {};
    settings = mkOption {
      type = types.attrsOf (types.oneOf [types.bool types.int types.str]);
      default = {};
      example = {"clipboard.enabled" = false;};
      description = "Keys of `switchblade config list`, reapplied on each service start.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [cfg.package];

    # Offered beside the rofi entries until parity is accepted.
    xdg.desktopEntries = {
      switchblade-calculator = {
        name = "Switchblade: Calculator";
        icon = "calc";
        exec = "${lib.getExe cfg.package} switchblade://mode/root";
        categories = ["Development"];
      };
      switchblade-emoji = {
        name = "Switchblade: Emoji";
        icon = "face-smile";
        exec = "${lib.getExe cfg.package} switchblade://mode/emoji";
      };
    };

    systemd.user.services.switchblade = {
      Unit = {
        Description = "Switchblade launcher";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        ExecStartPre = lib.mapAttrsToList setCommand cfg.settings;
        ExecStart = "${lib.getExe cfg.package} --background";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    # Niri has no GlobalShortcuts portal, so the built-in hotkey never fires.
    modules.desktop.window-managers.niri.keybindings."Mod+Alt+Space" = {
      title = "Toggle Switchblade";
      category = "Applications";
      keywords = ["launcher" "switchblade" "clipboard" "calculator"];
      props.repeat = false;
      action.spawn = [(lib.getExe cfg.package) "--toggle"];
    };

    modules.desktop.window-managers.niri.keybindings."Mod+Alt+F" = {
      title = "Search Files (Switchblade)";
      category = "Applications";
      keywords = ["files" "search" "switchblade"];
      props.repeat = false;
      action.spawn = [(lib.getExe cfg.package) "switchblade://command/search_files"];
    };
  };
}
