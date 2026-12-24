---
name: falcon
description: Use when changing the falcon server - its services, monitoring, alerting, probes, backups, secrets or network exposure.
---

# Falcon

Why: ADRs in [docs/adr](../../../docs/adr/) with `area: falcon`.
Host entry point: `hosts/modules/linux/configurations/falcon.nix`.

## Deploying

- Build with `make falcon/generate`. Run `make falcon/apply` only when asked.
- A build or evaluation is not runtime evidence; say what was not observed live.

## Exposure

- The general NixOS firewall is off: bind new listeners to loopback.
- Keep VictoriaMetrics, VictoriaLogs and the SNMP exporter on loopback, and
  ingestion ports filtered to their permitted interfaces.

## Secrets

- Never commit a secret or a hash. Copy it from the host's Passage entries into
  a root- or service-owned runtime file with an activation script.
- Keep an existing runtime file when Passage cannot be read, and restart the
  consumer with a path unit when the file changes.
- Do not create Passage entries or rotate credentials; document the step.

## Monitoring

- Add rules in your track's own file under
  `hosts/modules/linux/shared/grafana/fragments/`, using
  `hosts/modules/linux/shared/grafana/lib/interfaces.nix`. Add no `vmalert` or
  Alertmanager.
- Name alerts `<service>: <condition>`, with `service` the lowercase `SVC-*` id.
- LogsQL alert queries need `queryType: stats`. An empty result creates no
  instance, so detect missing data from VictoriaMetrics series.
- Label alerts `host`, `service`, `severity` and give them a `summary`
  annotation. Only the notifications fragment provisions policies; never relay
  raw log lines, and keep `$` out of the Discord template.
- Reference secrets as `$__file{...}`, and make sure the file always exists:
  Grafana does not start without it.
- Register probes in
  `hosts/modules/linux/shared/availability-probes/falcon-targets.nix`, and clear
  a target's `enable` when its service goes away.
- Interfaces, series and probe semantics:
  [FALCON_MONITORING.md](../../../docs/FALCON_MONITORING.md).

## Read before changing

| Area | Rule | Details |
| --- | --- | --- |
| Atuin server | Tailnet only: no nginx, LAN or Funnel; registration stays closed | [README](../../../hosts/modules/linux/shared/atuin/README.md) |
| ESPHome | The dashboard has no login: keep it on loopback | [README](../../../hosts/modules/linux/shared/esphome/README.md) |
| Grafana fragments | Add to list options; no secrets in fragments | [README](../../../hosts/modules/linux/shared/grafana/fragments/README.md) |
