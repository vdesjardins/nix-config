---
area: falcon
status: accepted
date: 2026-12-23
---

# Falcon loopback availability probes and target-key protocol exporter

Falcon runs Blackbox Exporter (`127.0.0.1:9115`) for HTTP, TCP banner, and DNS
probes alongside a custom loopback-only protocol exporter (`protocol_exporter.py`
on `127.0.0.1:9118`, `DynamicUser`, no capabilities) for MySQL/Dolt, MQTT, and
Frigate/go2rtc, labeled with the shared `SVC-*` contract (`host`, `service`,
`instance`, `type`, `probe`, `layer`, `kind`, `tier`). Scrape requests pass a
configured target key rather than an arbitrary URL or address so the protocol
exporter cannot be steered at other hosts, and every target separates
`layer="proxy"` from `layer="backend"` where applicable.

## Considered Options

- **Accepting arbitrary `target=` addresses in the protocol exporter or binding
  on `0.0.0.0`** — creates an SSRF surface and exposes listeners on a host where
  `networking.firewall.enable = false`.
- **Relying solely on systemd unit state or TCP port checks** — misses
  application-level failures such as broken Frigate RTSP stream producers,
  invalid nginx/TLS proxy responses, or MySQL query errors.

## Consequences

- **Proxy vs. backend fault isolation**: `layer="proxy"` failing while
  `layer="backend"` passes isolates nginx, DNS, or TLS/certificate issues; HTTP
  probes do not follow redirects and require body-regex proof plus valid TLS
  (`loopbackSelfSigned` is rejected on non-loopback URLs by module assertion).
- **Unauthenticated MQTT semantics**: without a `LoadCredential`
  `credentialFile`, a broker CONNACK refusal counts as liveness with
  `falcon_probe_authenticated = 0`, proving the broker itself answered MQTT and
  enforced auth.
- **Central target registry**: targets live in
  `availability-probes/falcon-targets.nix` rather than inside each service
  module, so disabling a service requires also clearing its probe target.
