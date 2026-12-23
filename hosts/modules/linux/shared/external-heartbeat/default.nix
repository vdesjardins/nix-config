{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.externalHeartbeat;
  envFile = "/var/lib/external-heartbeat/env";

  heartbeat = pkgs.writeShellApplication {
    name = "external-heartbeat";
    runtimeInputs = with pkgs; [coreutils curl gawk];
    text = builtins.readFile ./external-heartbeat.sh;
  };
in {
  options.modules.externalHeartbeat = {
    enable = lib.mkEnableOption "outbound dead-man-switch pings to an external uptime service (Healthchecks.io)";

    interval = lib.mkOption {
      type = lib.types.str;
      default = "1min";
      description = "Time between pings (systemd.time span). Set the external check's period and grace above this.";
    };

    hostPassageEntry = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "hosts/falcon/external-heartbeat/host-url";
      description = "Passage entry holding the ping URL of the host-liveness check. Detects power, host, and internet loss.";
    };

    grafana = {
      passageEntry = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "hosts/falcon/external-heartbeat/grafana-url";
        description = "Passage entry holding the ping URL of the Grafana-evaluation check. Pinged only while evaluations advance.";
      };

      metricsUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:3000/metrics";
        description = "Grafana Prometheus metrics endpoint that exposes grafana_alerting_rule_evaluations_total.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.hostPassageEntry != null || cfg.grafana.passageEntry != null;
        message = "modules.externalHeartbeat: set hostPassageEntry and/or grafana.passageEntry.";
      }
    ];

    system.activationScripts.external-heartbeat-secrets = {
      text = ''
        export HOME=/root
        install -d -m 700 -o root -g root /var/lib/external-heartbeat
        read_entry() {
          if [ -n "$1" ]; then
            ${pkgs.passage}/bin/passage "$1" 2>/dev/null || echo "Warning: passage secret $1 not found; external heartbeat check disabled until provisioned." >&2
          fi
        }
        HOST_URL="$(read_entry ${lib.escapeShellArg (toString cfg.hostPassageEntry)} || true)"
        GRAFANA_URL="$(read_entry ${lib.escapeShellArg (toString cfg.grafana.passageEntry)} || true)"
        cat << EOF > ${envFile}
        HEARTBEAT_HOST_URL=$HOST_URL
        HEARTBEAT_GRAFANA_URL=$GRAFANA_URL
        EOF
        chown root:root ${envFile}
        chmod 600 ${envFile}
      '';
    };

    systemd.services.external-heartbeat = {
      description = "Ping external dead-man-switch checks";
      after = ["network-online.target"];
      wants = ["network-online.target"];
      environment = {
        EH_STATE_DIR = "/var/lib/external-heartbeat";
        EH_METRICS_URL = lib.optionalString (cfg.grafana.passageEntry != null) cfg.grafana.metricsUrl;
      };
      serviceConfig = {
        Type = "oneshot";
        EnvironmentFile = "-${envFile}";
        ExecStart = lib.getExe heartbeat;
        StateDirectory = "external-heartbeat";
        TimeoutStartSec = 90;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    systemd.timers.external-heartbeat = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = cfg.interval;
        AccuracySec = "5s";
      };
    };
  };
}
