# ESPHome device freshness and Home Assistant entity-contract alerts.
# Consumes metrics emitted by `esphome-health-exporter` (127.0.0.1:9119).
{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaEsphomeAlerts;
  ifaces = import ../lib/interfaces.nix;

  promThresholdRuleData = {
    expr,
    evaluator,
    threshold,
    window ? 300,
  }: [
    {
      refId = "A";
      relativeTimeRange = {
        from = window;
        to = 0;
      };
      datasourceUid = ifaces.datasources.metrics;
      model = {
        refId = "A";
        inherit expr;
        instant = true;
        range = false;
        intervalMs = 1000;
        maxDataPoints = 43200;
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
in {
  options.modules.grafanaEsphomeAlerts.enable =
    lib.mkEnableOption "Grafana alert rules for ESPHome device freshness and HA entity references";

  config = lib.mkIf cfg.enable {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "esphome";
        folder = ifaces.folders.probes;
        interval = "1m";
        rules = [
          {
            uid = "esphome-epaper-panel-stale";
            title = "esphome: epaper-panel stale";
            condition = "B";
            data = promThresholdRuleData {
              expr = ''time() - esphome_device_last_seen_timestamp_seconds{device="epaper-panel"}'';
              evaluator = "gt";
              threshold = 3600;
            };
            noDataState = "Alerting";
            execErrState = "Error";
            "for" = "15m";
            labels = {
              inherit (ifaces) host;
              service = "esphome";
              severity = "warning";
            };
            annotations.summary = "E-paper panel has not checked in via mDNS for over 1 hour (check battery, Wi-Fi, or ESPHome).";
          }
          {
            uid = "esphome-ha-entity-missing";
            title = "esphome: missing home assistant entity";
            condition = "B";
            data = promThresholdRuleData {
              expr = "sum by (host) (esphome_ha_entity_present == bool 0)";
              evaluator = "gt";
              threshold = 0;
            };
            noDataState = "OK";
            execErrState = "Error";
            "for" = "5m";
            labels = {
              inherit (ifaces) host;
              service = "esphome";
              severity = "warning";
            };
            annotations.summary = "ESPHome references missing or disabled Home Assistant entities. In Explore, query esphome_ha_entity_present == 0 to find the affected entity ids.";
          }
        ];
      }
    ];
  };
}
