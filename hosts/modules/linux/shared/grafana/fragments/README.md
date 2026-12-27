# Grafana alerting fragments

Every `*.nix` file in this directory is imported by `../default.nix`. A
fragment is a plain NixOS module owned by one monitoring track. It adds to
list-typed options, which merge across fragments, so tracks never edit the
same file:

- `services.grafana.provision.datasources.settings.datasources`
- `services.grafana.provision.alerting.rules.settings.groups`
- `services.grafana.provision.alerting.contactPoints.settings.contactPoints`
- `services.grafana.provision.alerting.policies.settings.policies`
- `services.grafana.provision.alerting.muteTimings.settings.muteTimings`

Use `../lib/interfaces.nix` for data source UIDs, labels, severities and
folders. See `docs/FALCON_MONITORING.md` for the alerting contract and
Obsidian runbook pointers. Fragments contain no secrets: reference secret files
through Grafana `$__file{...}` expansion.
