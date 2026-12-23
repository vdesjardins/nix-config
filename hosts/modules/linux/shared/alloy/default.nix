{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.alloy;
  baseConfig = ./config;
  mergedConfig = pkgs.runCommand "alloy-config" {} ''
    mkdir -p $out
    cp ${baseConfig}/*.alloy $out/
    ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: file: ''cp ${file} "$out/${name}.alloy"'') cfg.extraConfigFiles)}
  '';
in {
  imports = [./options.nix];

  config = {
    services.alloy = {
      enable = true;

      configPath = mergedConfig;

      extraFlags = [
        "--server.http.listen-addr=127.0.0.1:12346"
        "--disable-reporting"
        # Required by syslog_format = "raw" (Omada syslog).
        "--stability.level=experimental"
      ];
    };

    systemd.services.alloy.serviceConfig.SupplementaryGroups = ["systemd-journal"];
  };
}
