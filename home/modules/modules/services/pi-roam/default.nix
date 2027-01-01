{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  cfg = config.modules.services.pi-roam;
  roam = lib.getExe my-packages.pi-roam;
in {
  options.modules.services.pi-roam.enable = lib.mkEnableOption "the loopback-only Pi Roam desktop service (requires the host device policy)";

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [my-packages.pi-roam];

    systemd.user.services.pi-roam = {
      Unit.Description = "Pi Roam (desktop, loopback only)";
      Install.WantedBy = ["default.target"];
      Service = {
        Type = "exec";
        ExecStartPre = "${lib.getExe' pkgs.diffutils "cmp"} -s /etc/pi/pi.json ${./device-policy.json}";
        ExecStart = "${roam} server --pi desktop --host 127.0.0.1 --port 8800";
        WorkingDirectory = "%h";
        UMask = "0077";
        Restart = "on-failure";
        RestartSec = "5s";
        # Foreground startup prints a live owner link. Do not forward either stream to journald.
        StandardOutput = "null";
        StandardError = "null";
      };
    };
  };
}
