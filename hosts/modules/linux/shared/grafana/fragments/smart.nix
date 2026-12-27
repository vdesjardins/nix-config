{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaSmartAlerts;
  ifaces = import ../lib/interfaces.nix;

  rule = id: title: severity: expr: summary: {
    uid = "smartd-${id}";
    title = "smartd: ${title}";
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
          expr = "max by (host, device) (${expr})";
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
    "for" = "2m";
    labels = {
      service = "smartd";
      inherit severity;
    };
    annotations.summary = "{{ $labels.host }} / {{ $labels.device }}: ${summary}";
  };
in {
  options.modules.grafanaSmartAlerts.enable = lib.mkEnableOption "Grafana SMART disk health alerts";

  config = lib.mkIf cfg.enable {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "smartd";
        folder = ifaces.folders.probes;
        interval = "1m";
        rules = [
          (rule "health" "SMART health failed" "critical"
            ''smartctl_device_smart_status{service="smartd"} == bool 0''
            "SMART health check failed. Verify backups and plan disk replacement.")
          (rule "critical-warning" "NVMe critical warning" "critical"
            ''smartctl_device_critical_warning{service="smartd"} > bool 0''
            "NVMe critical warning bitmask is nonzero.")
          # A nonzero first sample is a baseline, not a new media error.
          (rule "media-errors" "NVMe media errors rising" "critical"
            ''increase_prometheus({__name__=~"smartctl_device_media_errors(_total)?",service="smartd"}[1h]) > bool 0''
            "NVMe media/data-integrity errors increased in the past hour.")
          (rule "spare" "NVMe available spare below threshold" "critical"
            ''smartctl_device_available_spare{service="smartd"} < bool smartctl_device_available_spare_threshold{service="smartd"}''
            "NVMe available spare fell below the drive's own threshold.")
          (rule "temperature" "disk temperature high" "warning"
            ''smartctl_device_temperature{service="smartd",temperature_type="current"} >= bool 60''
            "Disk temperature is at least 60 °C.")
          (rule "wear" "NVMe endurance used" "warning"
            ''smartctl_device_percentage_used{service="smartd"} >= bool 90''
            "NVMe has used at least 90% of its estimated endurance.")
        ];
      }
    ];
  };
}
