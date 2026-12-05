{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.shell.tools.spotifyd;
in {
  options.modules.shell.tools.spotifyd = {
    enable = mkEnableOption "spotifyd";

    waitForNetwork = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Wait for a routable IPv4 interface managed by systemd-networkd before
        starting Spotifyd. Use only on Linux hosts using systemd-networkd.
        This prevents a boot-time mDNS failure that Spotifyd does not recover.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Leave settings and cached authentication alone; callers may configure
    # services.spotifyd.settings explicitly when needed.
    services.spotifyd.enable = true;

    systemd.user.services.spotifyd = mkIf (pkgs.stdenv.hostPlatform.isLinux && cfg.waitForNetwork) {
      Service = {
        # A user network-online.target cannot order against system units.
        # Check networkd's actual interface state instead. A failed pre-start
        # is retried by the upstream unit's Restart=always policy.
        ExecStartPre = ["${pkgs.systemd}/lib/systemd/systemd-networkd-wait-online --any --ipv4 --operational-state=routable --timeout=60"];
        TimeoutStartSec = 75;
      };
    };
  };
}
