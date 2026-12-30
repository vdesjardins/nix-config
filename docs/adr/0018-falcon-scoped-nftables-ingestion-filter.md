---
area: falcon
status: accepted
date: 2026-12-23
---

# Falcon scoped nftables ingestion filter without enabling the NixOS firewall

Falcon binds VictoriaMetrics (`8428`), VictoriaLogs (`9428`), and the SNMP
exporter (`9116`) to `127.0.0.1`, while keeping device syslog (`10514`/`10516`
TCP/UDP) and VictoriaTraces (`10428`) restricted by a dedicated
`inet falcon_ingestion` nftables table instead of enabling the global NixOS
firewall (`networking.firewall.enable` remains `false`).

## Considered Options

- **Enabling the global NixOS firewall on Falcon** — risks breaking unrelated
  LAN, Podman host-network, and container traffic across home-server workloads
  that currently assume default-open host networking.
- **Leaving ingestion listeners open on `0.0.0.0`** — exposes unauthenticated
  metrics, logs, and trace ingestion endpoints to the entire LAN.
- **Binding VictoriaTraces to a fixed tailnet IP** — breaks if the tailnet IP
  changes or before `tailscale0` comes up, and prevents local Grafana from
  reaching it on loopback.

## Consequences

- `inet falcon_ingestion` drops only disallowed traffic to the listed ingestion
  ports and never flushes unrelated nftables rules.
- Syslog (`10514`/`10516`) permits only loopback and `10.0.0.0/24` arriving on
  `enp1s0` for `10.0.0.50`; if Falcon's LAN addressing changes, this filter must
  be updated alongside network device targets. Syslog remains unauthenticated
  for permitted LAN hosts.
- The UniFi gateway listener (`10518`) follows the same rule, narrowed to the
  gateway address `10.0.0.1`.
- VictoriaTraces keeps its wildcard bind (`0.0.0.0:10428`), limited by both
  `inet falcon_ingestion` (`lo` and `tailscale0`) and systemd `IPAddressAllow`.
