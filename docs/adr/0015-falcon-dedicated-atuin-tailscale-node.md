---
area: falcon
status: accepted
date: 2026-12-23
---

# Dedicated Tailscale node for Falcon's SQLite Atuin sync server

Falcon runs a loopback-only SQLite-backed Atuin sync server (`127.0.0.1:8888`)
exposed exclusively over tailnet-only Tailscale HTTPS (`:443`) on a dedicated
userspace `atuin-tailscaled` node (`tag:atuin-server`, MagicDNS `atuin`). Atuin
is never exposed through nginx, LAN, Tailscale Funnel, or Falcon's primary
Tailscale identity.

## Considered Options

- **Exposing Atuin via Falcon's nginx vhost or primary `tailscaled` node** —
  broadens access to Falcon's general LAN/tailnet surface and makes it harder to
  isolate shell-history sync to explicitly approved `tag:atuin-client` devices
  (excluding the work Mac).
- **Running PostgreSQL for Atuin** — unnecessary operational overhead for a
  single-user sync server when SQLite WAL with online `sqlite3 .backup`
  snapshots and weekly restore drills suffices.

## Consequences

- `atuin-tailscale-serve` refuses any configuration with Tailscale Funnel
  enabled, and `openRegistration` defaults to `false` (toggled temporarily only
  for initial account creation).
- Dagu runs daily consistent online SQLite snapshots (`sqlite3 .backup` +
  `PRAGMA integrity_check`) to Backblaze B2 via Restic and a weekly
  `validate-restore-atuin` drill that boots an isolated `atuin-server` against a
  restored scratch copy.
