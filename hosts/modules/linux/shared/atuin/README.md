# Atuin Sync Server (`falcon`)

Self-hosted SQLite-backed Atuin sync server exposed exclusively over Tailscale
HTTPS on a dedicated `atuin` Tailscale node (`tag:atuin-server`), with online
SQLite backups to Backblaze B2 via Restic and automated restore validation.

## Architecture

- **Backend**: wraps NixOS `services.atuin` with `database.createLocally = false`,
  SQLite WAL database at `/var/lib/atuin/atuin-server.db`, static system user
  `atuin`, loopback-only bind (`127.0.0.1:8888`), `openFirewall = false`, and
  `openRegistration = false` by default.
- **Ingress**: dedicated `atuin-tailscaled` userspace-networking daemon
  (`/var/lib/atuin-tailscale/tailscaled.state`,
  `/run/atuin-tailscale/tailscaled.sock`) advertising only `tag:atuin-server` as
  MagicDNS node `atuin`. `atuin-tailscale-serve` configures tailnet-only HTTPS
  Serve on port `443` targeting `http://127.0.0.1:8888` and refuses any
  configuration with Funnel enabled. Atuin is never exposed through nginx, LAN,
  Funnel, or falcon's primary Tailscale identity.
- **Backups & Restore Drills**: Dagu runs `backup-atuin` daily (`15 3 * * *`),
  taking a consistent online SQLite snapshot as user `atuin` via `sqlite3 .backup`
  with a 30s busy timeout and `PRAGMA integrity_check` before backing up to B2
  with Restic, pruning, checking the repo, pinging Healthchecks.io, and alerting
  Discord on failure. `validate-restore-atuin` runs weekly (`25 4 * * 0`) to
  restore the latest snapshot into a staging directory, verify SQLite integrity
  and schema, and boot an isolated `atuin-server` against a scratch copy to check
  `/healthz` and `/`.
- **Monitoring**: `atuin-server` exposes Prometheus metrics on
  `127.0.0.1:8889/metrics`, scraped by VictoriaMetrics (`job_name = "atuin"`) to
  track request latency, errors, and sync contention. Snapshot logs record DB
  byte size and row counts (`users`, `store`, `history`) for growth tracking.

## Required Passage Secrets (Operator Provisioned)

Do not create these automatically; provision them in Passage on `falcon` before
enabling live sync/backups:

- `hosts/falcon/atuin/tailscale-auth-key` (optional one-time auth key tagged
  `tag:atuin-server` for initial node enrollment; once persistent state is stored
  in `/var/lib/atuin-tailscale/tailscaled.state`, remove the key from Passage)
- `hosts/falcon/backups/atuin/b2.key-id`
- `hosts/falcon/backups/atuin/b2.key`
- `hosts/falcon/backups/atuin/restic`
- `hosts/falcon/backups/atuin/healthchecks-url` (optional)

## Controlled Bootstrap

1. Ensure the tailnet policy grants `tag:atuin-client` HTTPS (`443`) to
   `tag:atuin-server` and enroll the dedicated `atuin` node (either via
   `hosts/falcon/atuin/tailscale-auth-key` or interactively):

   ```bash
   sudo -u atuin-tailscale tailscale \
     --socket=/run/atuin-tailscale/tailscaled.sock up \
     --hostname=atuin --advertise-tags=tag:atuin-server \
     --accept-dns=false --accept-routes=false --ssh=false
   ```

2. Verify tailnet-only HTTPS Serve and confirm Funnel is off:

   ```bash
   sudo -u atuin-tailscale tailscale \
     --socket=/run/atuin-tailscale/tailscaled.sock serve status
   ```

3. Temporarily set `modules.atuinServer.openRegistration = true` only while
   creating the single private account, then immediately set it back to `false`
   and re-apply so registration stays closed.

4. Escrow the Atuin encryption key separately before enrolling additional hosts,
   then trigger `backup-atuin` and `validate-restore-atuin` in Dagu.
