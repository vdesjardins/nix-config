---
area: falcon
status: accepted
date: 2026-12-23
---

# Local Alloy OTLP relay and strict privacy defaults for agent telemetry

Workstation and Falcon AI agents emit OTLP/HTTP telemetry to a local system
Alloy relay (`127.0.0.1:4318`) that stamps `host.name` and forwards metrics to
VictoriaMetrics, logs to VictoriaLogs, and traces to Falcon's VictoriaTraces
over Tailscale MagicDNS
(`http://falcon.cerberus-pollux.ts.net:10428/insert/opentelemetry`). Falcon
keeps VictoriaTraces wildcard-bound so local Grafana and remote tailnet relays
do not depend on a static tailnet IP, guarded by the `inet falcon_ingestion`
nftables table (`lo`/`tailscale0`) plus systemd `IPAddressAllow`; prompt and
tool-content capture stay disabled by default across agents.

## Considered Options

- **Agents exporting directly to Falcon endpoints** — duplicates backend URLs in
  every agent module and loses centralized `host.name` tagging.
- **Enabling full prompt and tool-output capture** — stores sensitive code,
  paths, and secrets in 7-day trace/log retention without per-user authorization
  inside the tailnet.
- **Binding VictoriaTraces to a single hardcoded tailnet IP** — breaks if the
  tailnet address changes or before `tailscale0` is up.

## Consequences

- **OpenCode wrapper requirement**: OpenCode's executable wrapper must set
  `OTEL_EXPORTER_OTLP_ENDPOINT` for both CLI and background-server invocations
  because the legacy `experimental.openTelemetry` setting does not initialize
  the pinned v2 exporters.
- **Grafana plugin requirement**: the VictoriaTraces datasource uses Grafana's
  separately installed `jaeger` plugin (`/select/jaeger`); provisioning the
  datasource without the plugin leaves it unusable in Explore.
- **Residual privacy limits**: Pi's strict privacy profile can still place
  prompt excerpts in span names, and OpenCode's exported logs are not guaranteed
  to redact all arguments or paths.
