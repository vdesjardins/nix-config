{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.otelRelay;
in {
  imports = [../alloy/options.nix];

  options.modules.otelRelay = {
    enable = lib.mkEnableOption "local Grafana Alloy OTLP relay with persistent bounded queues";
  };

  config = lib.mkIf cfg.enable {
    services.alloy = {
      enable = true;
      configPath = import ../alloy/merge-config.nix pkgs ./config config.services.alloy.extraConfigFiles;
      checkConfigFlags = [
        "--stability.level=public-preview"
      ];
      extraFlags = [
        "--server.http.listen-addr=127.0.0.1:12346"
        "--disable-reporting"
        # Required for otelcol.storage.file persistent sending queues.
        "--stability.level=public-preview"
      ];
    };

    systemd.services.alloy.serviceConfig = {
      # Bound memory and journal noise during prolonged downstream outages,
      # and keep service shutdown well below systemd's default 90s timeout.
      MemoryHigh = "384M";
      MemoryMax = "512M";
      LogRateLimitIntervalSec = "60s";
      LogRateLimitBurst = 20;
      TimeoutStopSec = "30s";
    };
  };
}
