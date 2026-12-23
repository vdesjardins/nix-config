{
  config,
  lib,
  ...
}: let
  cfg = config.modules.hostMetrics;
  ifaces = import ../grafana/lib/interfaces.nix;

  # node_exporter matches include patterns unanchored, so anchor them. `$$`
  # is systemd's escape for a literal `$` in ExecStart.
  alternation = names: "^(${lib.concatMapStringsSep "|" lib.escapeRegex names})$$";
in {
  options.modules.hostMetrics = {
    enable = lib.mkEnableOption "local node exporter scraped by VictoriaMetrics";

    port = lib.mkOption {
      type = lib.types.port;
      default = 9100;
      description = "Loopback port of the node exporter.";
    };

    mountPoints = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["/" "/boot"];
      description = ''
        Persistent mount points reported by the filesystem collector. A listed
        mount that disappears yields no series, so alerts detect it by absence.
      '';
    };

    systemdUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["nginx.service"];
      description = ''
        Full unit names reported by the systemd collector: the inventory's
        critical long-running units. Anything else, such as oneshots and
        optional services, is not exported. The collector is off when empty.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.prometheus.exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      inherit (cfg) port;
      enabledCollectors = lib.optional (cfg.systemdUnits != []) "systemd";
      extraFlags =
        ["--collector.filesystem.mount-points-include=${alternation cfg.mountPoints}"]
        ++ lib.optionals (cfg.systemdUnits != []) [
          "--collector.systemd.unit-include=${alternation cfg.systemdUnits}"
          "--collector.systemd.enable-restarts-metrics"
          "--collector.systemd.enable-start-time-metrics"
        ];
    };

    services.victoriametrics.prometheusConfig.scrape_configs = [
      {
        job_name = "node";
        scrape_interval = "15s";
        static_configs = [
          {
            targets = ["127.0.0.1:${toString cfg.port}"];
            labels = ifaces.targetLabels {
              service = "host";
              type = "host";
            };
          }
        ];
      }
    ];
  };
}
