---
area: falcon
status: accepted
date: 2026-12-23
---

# Falcon alerting in Grafana without vmalert or Alertmanager

Falcon uses Grafana-managed alerting directly against VictoriaMetrics and
VictoriaLogs (`victoriametrics-logs-datasource` with backend alerting enabled)
rather than deploying `vmalert` and Alertmanager. Verified on pinned Grafana
13.4.0, `victoriametrics-logs-datasource` 0.34.0, and VictoriaLogs 1.56.0 via
the loopback `alert-query-probe` flake check, this avoids operating two extra
alerting services on a single home server.

## Considered Options

- **`vmalert` + Alertmanager** — adds two daemons and splits alert rules,
  silences, and notification routing across separate tools from Grafana.

## Consequences

- **LogsQL alert query constraints**: alert rules must set `queryType: stats`
  (`statsQuery` silently returns raw log lines), and must set `execErrState`
  explicitly because LogsQL parse errors produce rule health `error`.
- **Empty grouped LogsQL results cannot detect silence**: an empty grouped
  LogsQL result (`stats by (...)`) yields rule health `ok` with no alert
  instance, so multi-series log ingestion-loss alerts must query VictoriaMetrics
  series instead, or use per-target ungrouped `stats count()` queries (which
  return `0` when no records match).
- **Scrape `up` labeling**: `metric_relabel_configs` does not touch
  scrape-generated `up` in VictoriaMetrics, so `instance="falcon"` and shared
  contract labels (`host`, `service`, `type`) must be set in
  `static_configs.labels` via `grafana/lib/interfaces.nix`.
- **Fragment ownership**: each monitoring track owns its own auto-imported file
  under `hosts/modules/linux/shared/grafana/fragments/` merging into list
  options, using lowercase `SVC-*` identifiers without prefix as `service`.
