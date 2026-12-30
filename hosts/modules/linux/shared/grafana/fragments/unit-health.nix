# Alerts on the `unit_health_*` series that `modules.unitHealth` hosts ship.
# A powered-off host has no series and stays quiet until `missingAfter`.
{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaUnitHealthAlerts;
  ifaces = import ../lib/interfaces.nix;

  rule = {
    id,
    title,
    severity,
    expr,
    summary,
    hold,
    evaluator ? "gt",
    threshold ? 0,
    labels ? {},
  }: {
    uid = "unit-health-${id}";
    title = "unit-health: ${title}";
    condition = "B";
    data = [
      {
        refId = "A";
        relativeTimeRange = {
          from = 3600;
          to = 0;
        };
        datasourceUid = ifaces.datasources.metrics;
        model = {
          refId = "A";
          inherit expr;
          instant = true;
          range = false;
        };
      }
      {
        refId = "B";
        datasourceUid = ifaces.datasources.expression;
        model = {
          refId = "B";
          type = "threshold";
          expression = "A";
          conditions = [
            {
              evaluator = {
                type = evaluator;
                params = [threshold];
              };
            }
          ];
        };
      }
    ];
    noDataState = "OK";
    execErrState = "Error";
    "for" = hold;
    labels = labels // {inherit severity;};
    annotations.summary = summary;
  };

  missingRule = host:
    rule {
      id = "missing-${host}";
      title = "no health data (${host})";
      severity = "warning";
      expr = ''absent_over_time(unit_health_last_run_timestamp_seconds{host="${host}"}[${cfg.missingAfter}])'';
      summary = "${host} has sent no unit health for ${cfg.missingAfter}: it is off, or the collector or its relay is broken.";
      hold = "5m";
      labels = {
        inherit host;
        service = "unit-health";
      };
    };

  collectorMissingRule = host:
    rule {
      id = "collector-missing-${host}";
      title = "collector not reporting (${host})";
      severity = "warning";
      # Fires when the host ships other metrics (e.g. smartd) without unit_health,
      # catching a missing collector or scrape config well before missingAfter.
      expr = ''(count by (host) ({host="${host}", __name__!~"unit_health_.*"}) > 0) unless (count by (host) (unit_health_last_run_timestamp_seconds{host="${host}"}) > 0)'';
      summary = "${host} is shipping other metrics but no unit health: the collector or its Alloy scrape is missing or broken.";
      hold = "10m";
      labels = {
        inherit host;
        service = "unit-health";
      };
    };

  unit = "{{ $labels.scope }} unit {{ $labels.unit }} on {{ $labels.host }}";
in {
  options.modules.grafanaUnitHealthAlerts = {
    enable = lib.mkEnableOption "Grafana alerts for unit and application health shipped by monitored hosts";

    expectedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Hosts that must report within `missingAfter`.";
    };

    missingAfter = lib.mkOption {
      type = lib.types.str;
      default = "24h";
      description = "How long an expected host may report nothing, for hosts that are not always on.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "unit-health";
        folder = ifaces.folders.units;
        interval = "1m";
        rules =
          [
            (rule {
              id = "inactive";
              title = "critical unit not active";
              severity = "critical";
              expr = "max by (host, service, scope, unit) (unit_health_active)";
              evaluator = "lt";
              threshold = 1;
              summary = "Critical ${unit} is not active.";
              # Longer than a restart during a switch, short enough to act on.
              hold = "3m";
            })
            (rule {
              id = "failed";
              title = "unit failed";
              severity = "warning";
              expr = "max by (host, service, scope, unit) (unit_health_failed)";
              summary = "The ${unit} is in the failed state.";
              hold = "2m";
            })
            (rule {
              id = "flapping";
              title = "unit restarting repeatedly";
              severity = "warning";
              # NRestarts counts only automatic restarts, not deliberate ones.
              expr = "max by (host, service, scope, unit) (increase_prometheus(unit_health_restarts[15m]))";
              threshold = 2;
              summary = "systemd restarted the ${unit} at least three times in 15 minutes.";
              hold = "0s";
            })
            (rule {
              id = "timer-overdue";
              title = "timer overdue";
              severity = "warning";
              expr = "max by (host, service, scope, unit) (unit_health_timer_overdue)";
              summary = "The ${unit} is inactive or has not fired on schedule.";
              hold = "5m";
            })
            (rule {
              id = "check";
              title = "application check failing";
              severity = "critical";
              expr = "max by (host, service, check) (unit_health_check_ok)";
              evaluator = "lt";
              threshold = 1;
              summary = "The {{ $labels.check }} check of {{ $labels.service }} fails on {{ $labels.host }}. See journalctl -u unit-health.";
              hold = "5m";
            })
            (rule {
              id = "stale";
              title = "collector stopped";
              severity = "warning";
              # Above the query lookback, so a shutdown does not look stale.
              expr = "max by (host) (time() - unit_health_last_run_timestamp_seconds)";
              threshold = 600;
              summary = "{{ $labels.host }} still ships metrics but unit-health has not run for 10 minutes.";
              hold = "2m";
              labels.service = "unit-health";
            })
          ]
          ++ lib.concatMap (host: [(missingRule host) (collectorMissingRule host)]) cfg.expectedHosts;
      }
    ];
  };
}
