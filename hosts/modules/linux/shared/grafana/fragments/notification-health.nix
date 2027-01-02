# Alerts when Grafana fails to deliver alert notifications (e.g. HTTP 429 rate
# limits or broken webhooks). Reads Grafana's own `/metrics` scraped into
# VictoriaMetrics.
{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaNotificationHealthAlerts;
  ifaces = import ../lib/interfaces.nix;
in {
  options.modules.grafanaNotificationHealthAlerts.enable =
    lib.mkEnableOption "Grafana alert rule for failed notification deliveries";

  config = lib.mkIf cfg.enable {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "grafana-notification-health";
        folder = ifaces.folders.pipeline;
        interval = "1m";
        rules = [
          {
            uid = "grafana-notification-delivery-failed";
            title = "grafana: notification delivery failed";
            condition = "B";
            data = [
              {
                refId = "A";
                relativeTimeRange = {
                  from = 900;
                  to = 0;
                };
                datasourceUid = ifaces.datasources.metrics;
                model = {
                  refId = "A";
                  # VictoriaMetrics `increase` catches a brand-new failure counter
                  # starting > 0 right after a restart without alerting on a flat
                  # historical counter.
                  expr = "sum by (integration) (increase(grafana_alerting_notifications_failed_total[15m]))";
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
                        type = "gt";
                        params = [0];
                      };
                    }
                  ];
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            "for" = "0s";
            labels = {
              inherit (ifaces) host;
              service = "grafana";
              severity = "warning";
            };
            annotations.summary = "Grafana failed to deliver {{ $labels.integration }} alert notifications in the last 15 minutes. Check journalctl -u grafana for HTTP status codes (e.g. 429 rate limits) or webhook errors.";
          }
        ];
      }
    ];
  };
}
