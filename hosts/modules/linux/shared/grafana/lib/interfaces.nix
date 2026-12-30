# Neutral monitoring interface constants shared by independent tracks
# (metrics, probes, logs, rules, notifications). Pure data and helpers: no
# options, no host state. Documented in docs/FALCON_MONITORING.md.
rec {
  host = "falcon";
  auditEventRoute = "event";

  # Stable Grafana data source UIDs. Rules and dashboards reference these,
  # never data source names.
  datasources = {
    metrics = "prometheus";
    logs = "victorialogs";
    auditLogs = "victorialogs-audit";
    vmMetrics = "victoriametrics";
    traces = "VictoriaTraces";
    expression = "__expr__";
  };

  # Alert label contract. Every rule sets `host`, `service` and `severity`;
  # `service` is the lowercase SVC-* identifier from FALCON_MONITORING.md.
  severities = ["critical" "warning" "info"];

  # Criticality tier to alert severity (tiers proposed in FALCON_MONITORING.md).
  tierSeverity = {
    C1 = "critical";
    C2 = "warning";
    C3 = "info";
  };

  # Normalized log severity written by log collectors to the `severity` field.
  # Syslog/journald PRIORITY numbers 0-7 map as listed.
  logSeverities = ["debug" "info" "warning" "error" "critical"];
  syslogSeverity = {
    "0" = "critical";
    "1" = "critical";
    "2" = "critical";
    "3" = "error";
    "4" = "warning";
    "5" = "info";
    "6" = "info";
    "7" = "debug";
  };

  # Alert folder per concern. One folder per owning track.
  folders = {
    metrics = "Falcon Host";
    probes = "Falcon Availability";
    logs = "Falcon Logs";
    jobs = "Falcon Jobs";
    pipeline = "Falcon Observability";
    external = "Falcon External";
    security = "Falcon Security";
    units = "Unit Health";
  };

  # Labels for every scrape target. Apply them in `static_configs.labels`:
  # `metric_relabel_configs` never touch the scrape-generated `up` series.
  # `instance` is pinned here (not rewritten later) so `up` and samples agree.
  targetLabels = {
    service,
    type,
    extra ? {},
  }:
    {
      inherit host service type;
      instance = host;
    }
    // extra;

  # Data block for a Grafana-managed rule over a VictoriaLogs LogsQL `stats`
  # query: reduce each series to its last value (drop NaN) then threshold.
  # `queryType = "stats"` is the plugin's instant stats type.
  logsStatsRuleData = {
    expr,
    threshold,
    window ? 900,
    evaluator ? "gt",
    datasourceUid ? datasources.logs,
  }: [
    {
      refId = "A";
      relativeTimeRange = {
        from = window;
        to = 0;
      };
      inherit datasourceUid;
      model = {
        refId = "A";
        inherit expr;
        queryType = "stats";
        editorMode = "code";
        intervalMs = 1000;
        maxDataPoints = 43200;
      };
    }
    {
      refId = "B";
      datasourceUid = datasources.expression;
      model = {
        refId = "B";
        type = "reduce";
        expression = "A";
        reducer = "last";
        settings.mode = "dropNN";
      };
    }
    {
      refId = "C";
      datasourceUid = datasources.expression;
      model = {
        refId = "C";
        type = "threshold";
        expression = "B";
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
}
