{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  cfg = config.modules.services.pi-roam;
  roam = lib.getExe my-packages.pi-roam;
  isolated = pkgs.writeShellApplication {
    name = "pi-roam-isolated";
    runtimeInputs = [pkgs.bash pkgs.bubblewrap pkgs.coreutils pkgs.curl pkgs.findutils pkgs.gawk pkgs.jq pkgs.slirp4netns pkgs.socat my-packages.pi-roam];
    inheritPath = false;
    text = ''exec bash ${./isolated.sh} "$@"'';
  };
in {
  options.modules.services.pi-roam = {
    enable = lib.mkEnableOption "the loopback-only Pi Roam desktop service (requires the host device policy)";
    sandbox = {
      enable = lib.mkEnableOption "running Pi Roam in isolated filesystem and network namespaces";
      stateDirectoryName = lib.mkOption {
        type = lib.types.strMatching "[a-zA-Z0-9][a-zA-Z0-9._-]*";
        default = "pi-roam-sandbox";
        description = "Name of the sandbox state directory under ~/.local/state, containing home and config subdirectories.";
      };
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [my-packages.pi-roam];

    systemd.user.services.pi-roam = {
      Unit.Description = "Pi Roam (desktop, loopback only)";
      Install.WantedBy = ["default.target"];
      Service =
        {
          Type = "exec";
          ExecStartPre = "${lib.getExe' pkgs.diffutils "cmp"} -s /etc/pi/pi.json ${./device-policy.json}";
          ExecStart =
            if cfg.sandbox.enable
            then "${lib.getExe isolated} %h/.local/state/${cfg.sandbox.stateDirectoryName} %t/pi-roam ${./device-policy.json}"
            else "${roam} server --pi desktop --host 127.0.0.1 --port 8800";
          WorkingDirectory = "%h";
          UMask = "0077";
          Restart = "on-failure";
          RestartSec = "5s";
          # Foreground startup prints a live owner link. Do not forward either stream to journald.
          StandardOutput = "null";
          StandardError = "null";
        }
        // lib.optionalAttrs cfg.sandbox.enable {
          RuntimeDirectory = "pi-roam";
          RuntimeDirectoryMode = "0700";
        };
    };
  };
}
