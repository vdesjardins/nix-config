{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkPackageOption;

  cfg = config.modules.desktop.extensions.switchblade;
in {
  options.modules.desktop.extensions.switchblade = {
    enable = mkEnableOption "the Switchblade launcher";
    package = mkPackageOption my-packages "switchblade" {};
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [cfg.package];

    systemd.user.services.switchblade = {
      Unit = {
        Description = "Switchblade launcher";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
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
  };
}
