---
name: falcon
description: Use when changing the falcon server - its services, monitoring, alerting, probes, backups, secrets or network exposure.
---

# Falcon

Follow these ADRs; to change a decision, supersede its ADR:

- [Falcon alerting in Grafana without vmalert or Alertmanager](../../../docs/adr/0012-falcon-grafana-alerting-without-vmalert.md)
- [Falcon loopback availability probes and target-key protocol exporter](../../../docs/adr/0013-falcon-loopback-availability-probes.md)
- [Falcon Discord notifications via $__file{} and Healthchecks.io dead-man switch](../../../docs/adr/0014-falcon-discord-notifications-and-dead-man-switch.md)
- [Dedicated Tailscale node for Falcon's SQLite Atuin sync server](../../../docs/adr/0015-falcon-dedicated-atuin-tailscale-node.md)
- [Local Alloy OTLP relay and strict privacy defaults for agent telemetry](../../../docs/adr/0016-agent-telemetry-otlp-relay-and-privacy.md)
- [Falcon scoped nftables ingestion filter without enabling the NixOS firewall](../../../docs/adr/0018-falcon-scoped-nftables-ingestion-filter.md)
- [Falcon incidents: unprivileged Investigator, owner-started Fixer](../../../docs/adr/0022-falcon-incident-investigator-fixer-split.md)

Incident vocabulary: [GLOSSARY.md](../../../GLOSSARY.md).

Host entry point: `hosts/modules/linux/configurations/falcon.nix`.

## Deploying

- Build with `make falcon/generate`. Run `make falcon/apply` only when asked.
- A build or evaluation is not runtime evidence; say what was not observed live.
- SSH as `admin@10.0.0.50`, the Makefile's deploy target. The login shell is
  zsh, so pipe scripts to `bash -s`.

## Exposure

- The general NixOS firewall is off: bind new listeners to loopback. A remote
  listener needs its port in the nftables filter in `falcon.nix`, and its service
  bound to `nftables.service`.
- Tailnet clients of a filtered port use `falcon.cerberus-pollux.ts.net`: bare
  `falcon` can resolve through LLMNR to the LAN address, which the filter drops.
  Tagged clients also need a grant for the port in the `tailscale-config` policy.
- Audit records arrive in VictoriaLogs tenant `AccountID 1`: keep the public log
  virtual host pinned to tenant `0`.
- Keep VictoriaMetrics, VictoriaLogs and the SNMP exporter on loopback, and
  ingestion ports filtered to their permitted interfaces.

## Secrets

- Never commit a secret or a hash. Copy it from the host's Passage entries into
  a root- or service-owned runtime file with an activation script.
- Keep an existing runtime file when Passage cannot be read, and restart the
  consumer with a path unit when the file changes.
- Check which config fields a consumer expands before leaving a placeholder in
  them: a syntax check passes on a literal `${VAR}`. `snmp_exporter` skips
  `community`, so it is rendered at service start.
- Do not create Passage entries or rotate credentials; document the step.

## Monitoring

- Add rules in your track's own file under
  `hosts/modules/linux/shared/grafana/fragments/`, using
  `hosts/modules/linux/shared/grafana/lib/interfaces.nix`. Add no `vmalert` or
  Alertmanager.
- Grafana does not start when a provisioned data source's uid differs from the
  one in its database. Change a uid with a temporary `deleteDatasources` entry,
  and remove it after the first successful start.
- Name alerts `<service>: <condition>`, with `service` the lowercase `SVC-*` id.
- LogsQL alert queries need `queryType: stats`. An empty grouped result
  (`stats by (...)`) creates no instance, so detect missing data from
  VictoriaMetrics series or per-target ungrouped `stats count()` queries.
- Label alerts `host`, `service`, `severity` and give them a `summary`
  annotation. Only the notifications fragment provisions policies; never relay
  raw log lines, and keep `$` out of the Discord template.
- Reference secrets as `$__file{...}`, and make sure the file always exists:
  Grafana does not start without it.
- Register probes in
  `hosts/modules/linux/shared/availability-probes/falcon-targets.nix`, and clear
  a target's `enable` when its service goes away.
- Workstation units are alerted here from `unit_health_*` series: choose what
  is critical in the watched host's `unitHealth` settings, not in the rules.
- Interfaces, series and probe semantics:
  [FALCON_MONITORING.md](../../../docs/FALCON_MONITORING.md).

## Read before changing

| Area | Rule | Details |
| --- | --- | --- |
| Atuin server | Tailnet only: no nginx, LAN or Funnel; registration stays closed | [README](../../../hosts/modules/linux/shared/atuin/README.md) |
| ESPHome | The dashboard has no login: keep it on loopback | [README](../../../hosts/modules/linux/shared/esphome/README.md) |
| Home Assistant | Config, packages and the Home dashboard are repo-managed: no people's names in entity ids | [README](../../../hosts/modules/linux/shared/home-assistant/README.md) |
| Grafana fragments | Add to list options; no secrets in fragments | [README](../../../hosts/modules/linux/shared/grafana/fragments/README.md) |
