# Agent telemetry

## Routing and supported signals

Agents on `v` send OTLP/HTTP to `127.0.0.1:4318`. The system Alloy relay adds
`host.name` from the OS hostname and forwards:

- Metrics to VictoriaMetrics.
- Logs to VictoriaLogs.
- Traces to VictoriaTraces on Falcon through Tailscale MagicDNS
  (`http://falcon.cerberus-pollux.ts.net:10428/insert/opentelemetry`).

Falcon's local Alloy also forwards traces from Dagu's Pi processes to
`http://127.0.0.1:10428/insert/opentelemetry`. VictoriaTraces retains seven days.
Its systemd IP allowlist permits localhost and Tailscale address ranges; Falcon's
host firewall is disabled. This relies on systemd's cgroup/BPF IP filtering and
does not provide per-user authorization inside the tailnet.

| Agent | Metrics | Traces | Logs |
| --- | --- | --- | --- |
| Pi with pi-opentelemetry | Yes | Yes | Not configured |
| Codex | Yes | Yes | Yes |
| Claude Code | Yes | Beta | Yes |
| OpenCode 2.4.5 | Not configured | Yes | Yes |
| Antigravity | Not configured | Not configured | Existing hooks |

Each agent module owns its configuration. OpenCode's executable wrapper supplies
its OTLP endpoint to both CLI and background-server invocations; the legacy
`experimental.openTelemetry` setting alone does not initialize the pinned v2
exporters. The pinned binary initializes trace and log exporters from
`OTEL_EXPORTER_OTLP_ENDPOINT`; no native metrics exporter was verified.

Apply both the system and Home Manager configurations on `v`. Restart existing
agent sessions afterward; a system collector reload does not update a running
agent's environment. Falcon's Grafana provisioning changes require its system
configuration to be applied separately. Telemetry service changes themselves do
not require a reboot; kernel/initrd changes may.

## Grafana

[Pi Agent Overview](https://grafana.kube-stack.org/d/pi-agent-overview/pi-agent-overview)
shows Pi activity, estimated cost, tokens, turn latency, and tool reliability.
The Host filter populates from `host.name` on Pi session metrics. Older samples
without that attribute remain visible under All.

This dashboard is Pi-specific: other agents do not share its metric schema.
Inspect their traces through the VictoriaTraces datasource in Explore and their
metrics through the Prometheus datasource. The trace-search link opens the last
hour and does not carry dashboard filters.

The VictoriaTraces datasource uses Grafana's separately installed `jaeger`
plugin and `http://127.0.0.1:10428/select/jaeger`. Provisioning the datasource
without installing the plugin creates an entry that cannot be used in Explore.
There is no separate Jaeger UI at the VictoriaTraces root URL.

## Privacy and interpretation

- Pi uses its strict privacy profile, but span names can still contain prompt
  excerpts. Strict does not mean content-free.
- Claude disables prompt, tool-detail, and tool-content collection; its tracing
  remains a beta feature. Codex disables user-prompt logging.
- OpenCode exports logs as well as traces. Do not assume those logs redact all
  arguments, paths, or other sensitive content.
- Costs are agent estimates, not invoices. Missing series are not proof of zero
  activity or zero failures.
- Pi does not provide a model/API error-rate metric. Tool failure percentage is
  based on tool results, not model requests.
- Short-lived counters can be undercounted. Concurrent Pi processes sharing a
  service/model lack a process identity, so overlapping cumulative counters can
  collide. Session duration also includes idle time; histogram percentiles are
  approximate, especially with sparse data.
- No metric-to-trace exemplar correlation or alert rules are configured.

## Verification

Build and validation commands:

```sh
nix develop -c prek run -a
nix develop -c nix build --no-link '.#homeConfigurations."vince@v".activationPackage'
nix develop -c nix build --no-link \
  .#checks.x86_64-linux.module-home-modules-modules-ai-agents-codex-assertions \
  .#checks.x86_64-linux.module-home-modules-modules-ai-agents-codex-check-exporterConfig
```

Runtime checks should include the collector, datasource health, and an actual
agent invocation. Query `/select/jaeger/api/services` on VictoriaTraces, then
`/select/jaeger/api/traces?service=<service>`; allow time for batching and
indexing. From a tailnet client, use
`http://falcon.cerberus-pollux.ts.net:10428`; on Falcon use
`http://127.0.0.1:10428`.

A Pi smoke prompt exported session, agent, and turn spans even when its model
request was rejected for unaccepted Radius terms. That verified trace transport,
not successful model access. Successful authenticated Codex and Claude requests
must be tested separately.

References:

- [Claude Code monitoring](https://code.claude.com/docs/en/monitoring-usage)
- [Pinned Codex configuration schema](https://github.com/openai/codex/blob/rust-v0.174.0/codex-rs/core/config.schema.json)
- [VictoriaTraces querying](https://docs.victoriametrics.com/victoriatraces/querying/)
- [Pi extension source](https://github.com/devkade/pi-opentelemetry/tree/v0.1.3)
