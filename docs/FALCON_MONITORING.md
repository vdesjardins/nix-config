# Falcon Monitoring Inventory

Initial workload inventory, criticality model and monitoring coverage matrix
for the `falcon` NixOS host (epic `nix-mm6`, story `nix-mm6.1`). Sibling
stories append clearly scoped sections; they should reference the stable
service identifiers (`SVC-*`) defined here rather than re-deriving them.

## Evidence model

| Tag | Meaning |
| --- | --- |
| **declared** | Read from the repository and the evaluated `nixosConfigurations.falcon`. |
| **runtime** | Observed with read-only commands on the live host. |
| **unverified** | Not observed. The audit command that would verify it is listed. |

- Snapshot: 2026-12-18, repository `4709c838`.
- The runtime evidence is a point-in-time snapshot. It is not a probe history.
- Runtime access was `ssh admin@10.0.0.50` (LAN) with read-only commands. The
  `falcon` hostname resolved to addresses that timed out from the audit
  workstation, so audit commands below use the LAN address as a parameter
  (`$FALCON`).
- No credentials, env files, or unredacted logs were read or recorded.
  Secret-bearing files (`/var/lib/dagu/env`, `/var/backups/*/env`,
  `/var/services/frigate/env`, `/var/acme/cloudflare/env`) are listed only as
  paths.
- A build or evaluation is not runtime evidence. Rows say which one applies.

## Effective configuration scope

Declared entry point is `hosts/modules/linux/configurations/falcon.nix`. The
effective set was taken from
`nix eval .#nixosConfigurations.falcon.config.{systemd.timers,virtualisation.oci-containers.containers}`,
not from imports alone.

- **Services that are not explicit imports:** `acme-order-renew-*` per vhost,
  `logrotate`, `fstrim`, `nix-gc`, `nix-optimise`, `podman-prune`, `tailscaled`,
  `sshd` and `nix-daemon` come from NixOS defaults or from the shared modules
  that `falcon.nix` imports (`shared.nix`, `nix.nix`, `tailscale.nix`,
  `shared/default.nix`, `acme.nix`, `podman.nix`).
- **`caddy.nix` exists but is not imported.** `shared/caddy.nix` is not in
  `falcon.nix`. Runtime confirms no Caddy unit. It is excluded (EX-1).
- **`otel-relay.nix` and `blocky.nix` are not imported by Falcon.** Excluded.
- **`home/users/vince-falcon.nix`** is a standalone Home Manager profile
  (desktop/dev roles only). It declares no services, and nothing on the host
  uses it. Runtime shows no `vince` account (`id vince` fails), and only
  `admin` has a user manager running `dbus-broker`. Excluded (EX-2).
- **Pending-deploy drift:** the running system closure
  (`…-3i88gx8y…-nixos-system-falcon-27.05.20261209.a349d4b`) differs from the
  closure evaluated at `4709c838` (`…-f2161jfw…`). The repository has changes
  that are not yet applied. Treat the declared rows as intent, and the runtime
  columns as truth. The `nixos-rebuild dry-activate` / `nix store diff-closures`
  comparison is unverified (A-15).

## Criticality model

Criticality is *proposed* for the owner's approval. Sibling stories should treat
the C1 set as the minimum paging set until it is revised here.

| Tier | Definition | Alerting intent |
| --- | --- | --- |
| **C1 critical** | Loss stops the house, or the ability to observe or reach the host. | Page on sustained failure. |
| **C2 important** | Degrades a function or loses data protection. The owner can wait hours. | Notify, group, no page. |
| **C3 low** | Convenience or periodic housekeeping. | Dashboard and daily digest only. |

Critical service set (C1): `SVC-HOST`, `SVC-SSH`, `SVC-TAILSCALE`,
`SVC-NETWORK`, `SVC-NGINX`, `SVC-HA`, `SVC-MQTT`, `SVC-FRIGATE`, `SVC-DOLT`,
`SVC-VM`, `SVC-VL`, `SVC-ALLOY`, `SVC-DAGU`.

## Scheduled maintenance windows

Timers use the host zone `America/New_York`. Dagu uses `America/Toronto`
(`DAGU_TZ`). They share the same offset.

| Window | When | Effect | Suppress |
| --- | --- | --- | --- |
| **MW-WEEKLY** | Mon 00:00–03:30 | Nix GC (Mon 00:00) and podman prune (Mon 00:11 plus up to 30 min random delay). Image pulls at 02:00. Restarts of Frigate, Home Assistant and it-tools at 02:30, and Omada at 03:00. | Container-down and probe failures for `SVC-FRIGATE`, `SVC-HA`, `SVC-ITTOOLS` and `SVC-OMADA` for up to 10 minutes after their restart time. Metrics gaps from restarts. |
| **MW-DAILY-BACKUP** | Daily 01:00–03:30 | Restic backups for HA (01:00) and Omada (01:20) via Dagu. Dolt backup at 03:00. | Backup-running state is expected. Do not alert on duration alone. |
| **MW-SUNDAY** | Sun 02:00–04:30 | `nix-update` Dagu run (Sun and Wed 02:00). Restore validation drills (HA 03:30, Omada 03:50, Dolt 04:10). Dolt `dolt_gc` after the Sunday backup. | Dagu run-in-progress. |
| **MW-ACME** | Daily, random up to 24 h | `acme-order-renew-*` per vhost. | Single failures. Alert on certificate expiry instead. |
| **MW-DEPLOY** | Operator-triggered | `make host/apply`. | Operator silences by hand. |

`nix-optimise` runs daily at 03:45 (+30 min random delay). `fstrim` runs
weekly. These are low-impact and need no suppression.

## Persistent storage and mounts

| ID | Path | Declared | Runtime | Used by | Notes |
| --- | --- | --- | --- | --- | --- |
| ST-ROOT | `/` | ext4 `by-uuid/773cd349-…` (`hardware/beelink.nix`) | `/dev/nvme0n1p2` ext4, 915 GiB, 553 GiB used (60–64 %) | everything below | Single disk, no redundancy. |
| ST-BOOT | `/boot` | vfat `by-uuid/F360-E048` | `/dev/nvme0n1p1` vfat, 511 MiB, 8 % | systemd-boot | Limited to 5 generations. |
| ST-DATA | `/data` | **no `fileSystems` entry** | **not a mount point**: a directory on ST-ROOT | Omada, Frigate media, HA config | See drift D-1. |
| ST-FRIGATE-MEDIA | `/data/frigate` | bind in Frigate container | 381 GiB | `SVC-FRIGATE` | Largest consumer. Capacity-growth alert candidate. |
| ST-HA | `/data/home-assistant` | bind in HA container | 415 MiB (`config/backups` is the backup source) | `SVC-HA` | |
| ST-OMADA | `/data/omada` | bind in Omada container | 1.4 GiB (`data/autobackup` is the backup source) | `SVC-OMADA` | |
| ST-CONTAINERS | `/var/lib/containers` | podman default | 29 GiB | all containers | Overlay mount on ST-ROOT. |
| ST-VM | `/var/lib/private/victoriametrics` | `StateDirectory` | 370 MiB, retention 35 d | `SVC-VM` | `/var/lib/victoriametrics` is a symlink (0 B). |
| ST-VL | `/var/lib/private/victorialogs` | `StateDirectory` | 5.8 MiB, retention 1 w | `SVC-VL` | Very small. See log coverage. |
| ST-VT | `/var/lib/private/victoriatraces` | `StateDirectory` | 3.8 MiB, retention 7 d | `SVC-VT` | |
| ST-GRAFANA | `/var/lib/grafana` | module default | 65 MiB | `SVC-GRAFANA` | |
| ST-DAGU | `/var/lib/dagu` | `daguDir` | 9.1 MiB | `SVC-DAGU` | |
| ST-DOLT | `/var/lib/dolt-beads` | `doltDataDir` | 35 MiB (databases `cos`, `nix`) | `SVC-DOLT` | |
| ST-FRIGATE-CFG | `/var/lib/frigate` | bind `/config` | 189 MiB | `SVC-FRIGATE` | |
| ST-BACKUP | `/var/backups/{dolt-beads,home-assistant,omada}` | tmpfiles / activation | 6.6 MiB / 8 KiB / 8 KiB | backup DAGs | Dolt local snapshots under `snapshots/`. Remote copy is B2 via restic. |
| ST-HARMONIA | `/var/lib/harmonia` | `keyDir` | 8 KiB | `SVC-HARMONIA` | Signing key, never record contents. |
| ST-ACME | `/var/lib/acme` | `security.acme` | 688 KiB | `SVC-ACME` | |
| ST-JOURNAL | `/var/log/journal` | default (`Audit=keep`) | 4 GiB | `SVC-JOURNALD` | No size cap declared. |

The block-device layout is a single NVMe (`nvme0n1`, 931.5 GiB) plus zram swap.
The remote backup target is Backblaze B2 bucket `kube-backups-home-server`
(restic). The credentials are not recorded.

## Coverage matrix: services

Columns: **ID** (stable identifier), **Owner** (module), **Crit.**, **Units**
(systemd or container), **Probe** (endpoint/protocol, expected status),
**Metrics** (existing source today), **Logs** (current destination), **Cadence**
(timers), **Evidence**.

Legend for `Metrics` and `Logs`: *none* means no source exists today. The
state is recorded, not an assumed default.

| ID | Owner (module) | Crit. | Units | Probe (proposed) | Metrics today | Logs today | Cadence | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| SVC-HOST | `falcon.nix`, `boot.nix`, `amd.nix`, `hardware/beelink.nix` | C1 | system (`systemctl is-system-running`) | External reachability (nix-mm6.13) | none (no node exporter) | journald (4 GiB, local only) | none | runtime: `running`, 0 failed units |
| SVC-SSH | `shared/default.nix` | C1 | `sshd.service` | TCP 22, SSH banner | none | journald only | none | runtime: listening on `0.0.0.0:22`, `[::]:22` |
| SVC-TAILSCALE | `tailscale.nix` | C1 | `tailscaled.service` | `tailscale status` Online, peer ping | none | journald only | none | runtime: running, `Online: true` |
| SVC-NETWORK | `networking.nix` | C1 | `systemd-networkd`, `systemd-resolved` | LAN gateway reachability | none | journald only | none | runtime: both running |
| SVC-NGINX | `harmonia.nix`, `grafana`, … (each vhost) | C1 | `nginx.service` | Per vhost (SVC-VHOSTS below), HTTPS 200 | none (no stub_status) | journald only | none | runtime: 9 vhosts answer (grafana 302 to login) |
| SVC-ACME | `acme.nix` | C2 | `acme-order-renew-<vhost>.timer/.service` | Certificate expiry per vhost | none | journald only | daily, ≤24 h random delay | runtime: all 9 last result `success`. Expiry unverified (A-9) |
| SVC-HARMONIA | `harmonia.nix` | C2 | `harmonia.service` | `http://127.0.0.1:5005/nix-cache-info` 200; `https://cache.kube-stack.org/nix-cache-info` 200 | none | journald only | none | runtime: 200 |
| SVC-NIX | `nix.nix` | C3 | `nix-daemon.service`, `nix-gc.timer`, `nix-optimise.timer` | none (excluded from probing) | none | journald only | Mon 00:00; daily 03:45 | runtime: timers present |
| SVC-DAGU | `shared/dagu` | C1 | `dagu.service` | `http://127.0.0.1:8091/api/v1/metrics` 200 (public metrics, no auth); `https://dagu.kube-stack.org/` 200 | VM job `dagu` (15 s) | VictoriaLogs `{job="dagu"}` via Alloy journal | per-DAG, see SVC-JOBS | runtime: up=1; 922 log lines in 7 d |
| SVC-DOLT | `shared/dolt-beads` | C1 | `dolt-beads.service` | TCP `<tailscale-ip>:3307` (MySQL protocol; auth required, so TCP-connect only) | none | journald only (`--loglevel warning`) | backup via Dagu | runtime: listening on tailnet IPv4 only; databases `cos`, `nix` |
| SVC-VM | `victoriametrics.nix` | C1 | `victoriametrics.service` | `http://127.0.0.1:8428/health` 200 | self-scrape (`-selfScrapeInterval=15s`) | journald only | none | runtime: 200 |
| SVC-VL | `victorialogs.nix` | C1 | `victorialogs.service` | `http://127.0.0.1:9428/health` 200 | VM job `victorialogs` | journald only | none | runtime: 200, up=1 |
| SVC-VT | `victoriatraces.nix` | C2 | `victoriatraces.service` | `http://127.0.0.1:10428/health` 200 | none | journald only | none | runtime: 200 |
| SVC-GRAFANA | `shared/grafana` | C2 | `grafana.service` | `http://127.0.0.1:3000/api/health` 200 | none | journald only | none | runtime: 200 |
| SVC-ALLOY | `shared/alloy` | C1 | `alloy.service` | `http://127.0.0.1:12346/-/ready` 200 | none (no self-scrape job) | journald only | none | runtime: 200 |
| SVC-CADVISOR | `cadvisor.nix` | C2 | `cadvisor.service` | `http://127.0.0.1:5000/metrics` 200 | VM job `cadvisor` | journald only | none | runtime: up=1 |
| SVC-SNMPEXP | `snmp-exporter.nix` | C2 | `prometheus-snmp-exporter.service` | `http://127.0.0.1:9116/` 200 | VM job `snmp-exporter` | journald only | none | runtime: up=1 |
| SVC-HA | `home-assistant.nix` | C1 | `podman-home-assistant.service` (container `home-assistant`, host network) | `http://127.0.0.1:8123/` 200; `https://home-assistant.kube-stack.org/` 200 | cAdvisor container metrics | journald via podman log driver | restart Mon 02:30; pull Mon 02:00; backup 01:00 | runtime: Up 4 d, 200 |
| SVC-MQTT | `mosquitto.nix` | C1 | `podman-mosquitto.service` | TCP 1883 open. MQTT auth required (`allow_anonymous false`), so no authenticated check without a credential | cAdvisor | journald | pull Mon 02:00; **no restart timer** | runtime: Up 5 d, 1883 and 9001 open |
| SVC-FRIGATE | `frigate.nix` | C1 | `podman-frigate.service` (container `frigate`) | `https://127.0.0.1:8971/` 200 (login). go2rtc `http://127.0.0.1:1984/api` 200. RTSP 8554 TCP | cAdvisor | journald. In-container logs go to `/config` and `/media`, so file collection is nix-mm6.5 | restart Mon 02:30; pull Mon 02:00 | runtime: Up 4 d, 8971 and 1984 return 200 |
| SVC-GO2RTC | `frigate.nix` (embedded) | C1 | in `podman-frigate.service` | `http://127.0.0.1:1984/api` 200 | none | in Frigate logs | with Frigate | runtime: 200 |
| SVC-FFMPEG | `frigate.nix` (child processes) | C1 | in `podman-frigate.service` | Frigate camera FPS via Frigate stats API (needs auth, so unverified) | none | in Frigate logs | with Frigate | unverified (A-11) |
| SVC-OMADA | `omada-controller.nix` | C2 | `podman-omada.service` (container `omada`) | `https://127.0.0.1:8043/` 200 (self-signed upstream) | cAdvisor; SNMP of devices | journald; controller logs under `/data/omada/logs` | restart Mon 03:00; pull Mon 02:00; backup 01:20 | runtime: Up 4 d, 200 |
| SVC-ITTOOLS | `it-tools.nix` | C3 | `podman-it-tools.service` | `http://127.0.0.1:9000/` 200 | cAdvisor | journald | restart Mon 02:30; pull Mon 02:00 | runtime: Up 4 d, 200. Image tag is `latest` |
| SVC-PODMAN | `podman.nix` | C2 | `podman-prune.timer`, `update-containers.timer/.service` | last-run result of `update-containers.service` | none | journald | prune weekly (Mon 00:11); pull Mon 02:00 | runtime: timers ran 2026-12-14 |
| SVC-JOURNALD | systemd default | C2 | `systemd-journald.service` | none | none | n/a (source) | none | runtime: 4 GiB on disk |
| SVC-VHOSTS | each service module | C1 | `nginx.service` | `https://<name>.kube-stack.org/`: `cache`, `dagu`, `frigate`, `grafana` (302), `home-assistant`, `it-tools`, `logs`, `metrics`, `omada` | none | journald only | none | runtime: 200 or 302 for all nine |

### Scheduled jobs and backups (`SVC-JOBS`)

| ID | Definition | Schedule | Runner | Failure signal today | Freshness evidence |
| --- | --- | --- | --- | --- | --- |
| JOB-BACKUP-HA | `backup-home-assistant` DAG (`mkResticBackupDag`) | `0 1 * * *` | Dagu | Discord webhook plus optional Healthchecks.io ping | runtime: `dagu_dag_runs_total_by_dag` shows 1 succeeded since Dagu start. Last-run time unverified (A-12) |
| JOB-BACKUP-OMADA | `backup-omada` DAG | `20 1 * * *` | Dagu | same | same |
| JOB-BACKUP-DOLT | `dolt-beads-backup` DAG | `0 3 * * *` (Dolt GC on Sundays) | Dagu | same | same |
| JOB-VALIDATE-HA | `validate-restore-home-assistant` | `30 3 * * 0` | Dagu | unverified (no handler read) | run directory exists. Result unverified |
| JOB-VALIDATE-OMADA | `validate-restore-omada` | `50 3 * * 0` | Dagu | same | same |
| JOB-VALIDATE-DOLT | `validate-restore-dolt-beads` | `10 4 * * 0` | Dagu | same | same |
| JOB-NIXUPDATE | `nix-update` DAG | `0 2 * * 0,3` | Dagu | Discord (`notify_discord` step) | run directory exists. Result unverified |
| JOB-RESTORE-* | `restore-{omada,home-assistant,dolt-beads}` | manual | Dagu | n/a | on-demand, excluded from freshness |
| JOB-ACME | `acme-order-renew-*` | daily | systemd | systemd unit failure | runtime: all `success` |
| JOB-PODMAN-PULL | `update-containers.service` | Mon 02:00 | systemd | systemd unit failure | runtime: ran 2026-12-14 02:00 |
| JOB-RESTART-* | `restart-{frigate,home-assistant,it-tools,omada}` | Mon 02:30 (Omada 03:00) | systemd | systemd unit failure | runtime: ran 2026-12-14 |
| JOB-HOUSEKEEPING | `nix-gc` (Mon 00:00), `nix-optimise` (03:45), `podman-prune` (Mon 00:11), `fstrim` (weekly), `logrotate` (hourly), `systemd-tmpfiles-clean` | as listed | systemd | none | runtime: timers present |

Because Dagu is enabled, the standalone `services.restic.backups.*` fallbacks
for Omada and Home Assistant are disabled (`lib.mkIf (!daguEnabled)`). Runtime
confirms no `restic-backups-*` timers.

### Network and external endpoints

| ID | Target | Source | Proposed probe | Evidence |
| --- | --- | --- | --- | --- |
| NET-SWITCH | `10.0.0.2` (TrendNet switch) | VM job `snmp` | `up{job="snmp"}` | runtime: up=1 |
| NET-GATEWAY | `10.0.0.1` (UniFi Cloud Gateway Max) | VM job `snmp-gateway` | `up{job="snmp-gateway"}` | runtime: **up=0** (scrape error). See drift D-3 |
| NET-EAP | `10.0.0.104`, `10.0.0.109` | VM job `snmp-eap` | `up{job="snmp-eap"}` | runtime: up=1 for both |
| NET-SYSLOG | Alloy listeners UDP/TCP `10514` (rfc5424), `10516` (raw, Omada) | Alloy | Log arrival in VictoriaLogs | runtime: **no `job=syslog*` entries in 7 d**. See drift D-4 |
| NET-OTLP | Alloy `127.0.0.1:4318` (local only) | Alloy | n/a | runtime: listening |

SNMP community strings are present in `snmp-exporter.nix`. They are not
reproduced here (see D-10).

## Metric and log sources today (summary)

- **Metrics (VictoriaMetrics `:8428`, 35 d):** jobs `dagu`, `victorialogs`,
  `cadvisor`, `snmp-exporter`, `snmp`, `snmp-gateway`, `snmp-eap`. There is
  no node/host exporter, no systemd exporter, no nginx exporter, no Alloy
  self-scrape, no Grafana self-scrape, no VictoriaMetrics `job` for itself
  beyond built-in self-scrape. Host, filesystem and systemd health metrics belong
  to nix-mm6.6.
- **Logs (VictoriaLogs `:9428`, 1 w, `maxBackfillAge` 1 h):** Alloy forwards only
  `_SYSTEMD_UNIT=dagu.service` journal entries, plus syslog and local OTLP. All
  Falcon-origin streams observed in the last day were `{job="dagu"}`. Every other
  observed stream originated from the audit workstation through OTLP
  (`host.name="v"`). Podman's log driver is `journald` for all five containers,
  but nothing reads the journal for them. Log coverage is nix-mm6.3, 4 and 5.
- **Alerting:** none provisioned in Grafana. The only existing failure
  notifications are Dagu `handler_on.failure` Discord posts and optional
  Healthchecks.io pings for the three backup DAGs.

## Drift between declared and running state

| ID | Finding | Evidence | Impact |
| --- | --- | --- | --- |
| D-1 | `/data` is declared nowhere as a mount and is not one at runtime. Frigate media (381 GiB), HA and Omada state live on the root ext4 filesystem. | `findmnt`, `lsblk`: only `/`, `/boot`. `df /data` reports `/`. | A `/data` mount alert would never fire. Disk-full alerts must be on `/`. Frigate growth can fill the root filesystem. |
| D-2 | Running closure differs from the closure evaluated at `4709c838`. | `readlink /run/current-system` vs `nix eval …toplevel.outPath`. | Repository has undeployed changes. Declared rows may not yet be live. |
| D-3 | VM scrape job `snmp-gateway` is declared but `up=0`. | Diagnosed 2026-12-22: `10.0.0.1` refuses SNMP from Falcon (`recvfrom: connection refused` on UDP 161). The decommissioned ER707-M2 was replaced by a UniFi Cloud Gateway Max at the same address, and SNMP is not enabled on it yet. The exporter config is valid and the switch and EAP jobs scrape fine. | The gateway SNMP dashboards and any alert on them are blind. Fix is device-side: enable SNMP (v2c) in the UniFi Network settings with the `ucg_v2` community, then expect `up=1`. |
| D-4 | Omada syslog listeners (`10516`) are declared and bound, but VictoriaLogs holds no `job=syslog*` entries in 7 days. | LogsQL `job:syslog*` returned nothing. | Either the devices do not send syslog to Falcon, or ingestion fails. Unverified (A-13). |
| D-5 | `/var/lib/acme` holds directories for `kestra.kube-stack.org` and `windmill.kube-stack.org`, which no declared vhost uses. | `ls /var/lib/acme`. | Stale state, no alerting impact. Exclude from certificate alerts. |
| D-6 | `/var/lib/dagu/dags/wiki/` exists (empty) but is not declared. `activationScript` removes only `*.yaml`. | `ls`. | Harmless. Drift in the Dagu DAG directory. |
| D-7 | Containers all report `restart policy: no`, and `podman-*.service` units carry the restart behaviour. Mosquitto has a pull timer but no restart timer, so it keeps running the old image until a manual restart. | `podman inspect`. | Image updates are not applied to Mosquitto. |
| D-8 | Victoria\* and Dagu-metrics endpoints bind `0.0.0.0` on a host with `networking.firewall.enable = false`. VictoriaTraces restricts by `IPAddressAllow`, VM and VL do not. | `ss -ltnup`: `0.0.0.0:{8428,9428,10428}`, `*:9116`, `*:10514`, `*:10516`. | Exposure finding for the owner. Out of scope to fix here. |
| D-9 | `vince-falcon.nix` has no runtime counterpart. No `vince` account exists on Falcon. | `id vince`, `loginctl`. | No user services to monitor. |
| D-10 | Secrets and hashes were committed in plain text: SNMP community strings, a Mosquitto password hash and the `admin` password hash. | Source inspection. Values deliberately not reproduced. | Resolved in nix-mm6.19: values moved to `passage`-provisioned runtime files; see "Secrets out of plaintext and rotation decision (nix-mm6.19)" below for rotation. |

## Exclusions

| ID | Item | Rationale |
| --- | --- | --- |
| EX-1 | `shared/caddy.nix` | Not imported by Falcon. No runtime unit. |
| EX-2 | `home/users/vince-falcon.nix` and its Home Manager roles | No such user on the host. Declares no services. |
| EX-3 | `shared/otel-relay.nix`, `shared/blocky.nix` | Not imported by Falcon. |
| EX-4 | Desktop modules (`desktop.nix`, `greetd.nix`, `pipewire.nix`, …) | Not imported by Falcon. |
| EX-5 | `nix-daemon`, `nix-gc`, `nix-optimise`, `fstrim`, `logrotate`, `systemd-tmpfiles-clean`, `nscd`, `systemd-timesyncd`, `systemd-udevd`, `systemd-oomd`, `systemd-logind`, `dbus-broker`, `getty@tty1`, `user@1001` | OS plumbing. A failure surfaces through the generic failed-unit alert (nix-mm6.6) and does not need a dedicated probe. |
| EX-6 | `restore-*` Dagu DAGs | Manual only. |
| EX-7 | Stale ACME state for kestra/windmill | See D-5. |
| EX-8 | Authenticated deep checks (MQTT publish/subscribe, Frigate camera FPS, Home Assistant API) | Need credentials. Out of scope for this story, deferred to nix-mm6.7 with an approved secret path. |

## Hand-off to sibling stories

- **nix-mm6.3 / 4 / 5 (logs):** Falcon currently ships only `dagu.service`
  journald and untested syslog. Every other row's `Logs today` is a gap to
  close. Podman uses the `journald` driver.
- **nix-mm6.6 (host metrics):** the filesystem that matters is `/`
  (D-1). Cover `/boot`, `/var/lib/containers`, journal size and failed units.
- **nix-mm6.7 (probes):** use the `Probe` column. Keep to unauthenticated
  checks. Vhost certificates are the only external TLS endpoints.
- **nix-mm6.9 / 10 (alerts):** suppress per the maintenance windows.
- **nix-mm6.11 (jobs):** use JOB-\* IDs. Dagu exposes
  `dagu_dag_runs_total_by_dag` and `dagu_dag_run_duration_seconds`. A
  last-success timestamp metric was not found in the output sampled (A-12).
- **nix-mm6.13 (external):** Falcon cannot report its own power or network
  failure. SVC-HOST has no alternative signal today.

## Audit commands (re-run to refresh runtime evidence)

All commands are read-only. Set `FALCON=admin@10.0.0.50`
(a hostname that resolves to a reachable address also works).

```bash
VHOSTS="cache dagu frigate grafana home-assistant it-tools logs metrics omada"
VM=http://127.0.0.1:8428
VL=http://127.0.0.1:9428

# A-1 system state and failed units
ssh $FALCON 'systemctl is-system-running; systemctl --failed --no-legend'
# A-2 running services and timers
ssh $FALCON 'systemctl list-units --type=service --state=running \
  --no-legend --plain'
ssh $FALCON 'systemctl list-timers --all --no-legend'
# A-3 containers and log driver
ssh $FALCON 'sudo -n podman ps -a \
  --format "{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}"'
ssh $FALCON 'sudo -n podman info --format "{{.Host.LogDriver}}"'
# A-4 listening sockets
ssh $FALCON 'ss -Hltnup'
# A-5 mounts and storage
ssh $FALCON 'findmnt -rn -t ext4,vfat; df -h / /boot /data'
ssh $FALCON 'lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS'
ssh $FALCON 'sudo -n du -sh /var/lib/private/victoria* /var/lib/grafana \
  /var/lib/dagu /var/lib/dolt-beads /var/lib/frigate /data/* \
  /var/lib/containers /var/backups/*'
# A-6 scrape health (inspect lastError for snmp-gateway)
ssh $FALCON "curl -s '$VM/api/v1/query?query=up'"
ssh $FALCON "curl -s $VM/api/v1/targets"
# A-7 VictoriaLogs ingestion by job over 7 days
ssh $FALCON "curl -s $VL/select/logsql/query \
  -d 'query=* | stats by (job) count() c' -d 'start=7d'"
# A-8 vhost probes
ssh $FALCON "for h in $VHOSTS; do curl -sk -o /dev/null \
  -w \"\$h %{http_code}\n\" --resolve \$h.kube-stack.org:443:127.0.0.1 \
  https://\$h.kube-stack.org/; done"
# A-9 certificate expiry (unverified: openssl was unavailable on the host)
ssh $FALCON "for h in $VHOSTS; do echo | openssl s_client \
  -connect 127.0.0.1:443 -servername \$h.kube-stack.org 2>/dev/null \
  | openssl x509 -noout -enddate; done"
# A-10 Dagu metrics
ssh $FALCON 'curl -s http://127.0.0.1:8091/api/v1/metrics \
  | grep -E "^dagu_(dag_runs_total_by_dag|dags_total)"'
# A-11 Frigate camera health: needs an authenticated Frigate API (unverified)
# A-12 last success per backup DAG: Dagu UI or `dagu status <dag>` (unverified)
# A-13 Omada syslog: confirm devices target <falcon>:10516, then query
#      LogsQL `job:syslog-omada`
# A-14 declared timers and containers
nix develop -c nix eval --json \
  '.#nixosConfigurations.falcon.config.systemd.timers' \
  --apply 'ts: builtins.mapAttrs (n: t: t.timerConfig.OnCalendar or null) ts'
CFG='.#nixosConfigurations.falcon.config'
nix develop -c nix eval --json \
  "$CFG.virtualisation.oci-containers.containers" \
  --apply 'c: builtins.mapAttrs (n: v: v.image) c'
# A-15 declared vs running closure
nix develop -c nix eval --raw \
  '.#nixosConfigurations.falcon.config.system.build.toplevel.outPath'
ssh $FALCON 'readlink /run/current-system'
```

## Unverified items

| Item | Reason | Command |
| --- | --- | --- |
| Certificate expiry dates | `openssl` produced no output on the host | A-9 |
| Last-success time of each backup and restore-validation DAG | Only run counts since the last Dagu start were readable | A-12 |
| Frigate camera and ffmpeg health | Needs an authenticated API | A-11 |
| MQTT broker functional check | Needs credentials | EX-8 |
| Whether SNMP is enabled on the UniFi Cloud Gateway Max | Device-side setting. Diagnosed as refused (D-3) | A-6 |
| Whether Omada devices send syslog to Falcon | Device-side setting | A-13 |
| Healthchecks.io and Discord webhook configuration | Secret-backed, deliberately not read | none |
| Declared-vs-running change set | Needs a closure diff | A-15 |

## Alerting architecture and monitoring interfaces (nix-mm6.2)

Constants (data source UIDs, label names, severities, folders, target labels,
rule-data helper) live in
`hosts/modules/linux/shared/grafana/lib/interfaces.nix`. This section records
only what the code cannot show.

**Decision.** Grafana-managed alerting works on the pinned Grafana 13.4.0,
`victoriametrics-logs-datasource` 0.34.0 (`backend` and `alerting` enabled) and
VictoriaLogs 1.56.0. No `vmalert` or Alertmanager is added. Proof is the flake
check `module-hosts-modules-linux-shared-grafana-check-alert-query-probe`
(loopback fixtures: multi-service count, empty result, query failure,
provisioned `discord` contact point; no message is sent).

**Findings that constrain rules.**

- Alert queries need `queryType: stats`. `statsQuery` silently returns raw lines.
- An empty LogsQL result yields rule health `ok` and no instance. It cannot
  detect "no logs at all", so ingestion-loss alerts (nix-mm6.12) must use
  VictoriaMetrics series.
- A LogsQL parse error gives rule health `error`. Set `execErrState` per rule.
- `metric_relabel_configs` does not touch the scrape-generated `up`
  (verified on VictoriaMetrics 1.158.0). Labels, including `instance`, are set
  in `static_configs.labels` through `targetLabels`. The `dagu`, `victorialogs`
  and `cadvisor` jobs now do this, so their `up` has `instance="falcon"`.

**Conventions.** `service` is the lowercase `SVC-*` id without prefix. Alert
names are `<service>: <condition>`. Probe targets (nix-mm6.7) are
`{ service; kind = "http"|"tcp"|"dns"|"mysql"|"mqtt"|"frigate"; layer;
url|address; expectStatus; bodyRegex; tier; labels }`
(see "Availability probes" below).
Collectors write the normalized log `severity` field.

**File ownership.** Each track adds its own file under
`grafana/fragments/` (auto-imported, merges into list options):

| Track | File |
| --- | --- |
| nix-mm6.6 host metrics | `host-metrics.nix` |
| nix-mm6.7 probes | `probes.nix` |
| nix-mm6.8 notifications | `notifications.nix` |
| nix-mm6.10 log alerts | `log-alerts.nix` |
| nix-mm6.11 jobs | `jobs.nix` |
| nix-mm6.12 pipeline | `pipeline.nix` |
| nix-ap8.4 audit alerts | `audit.nix` |

nix-mm6.4/.5 own `shared/alloy/config/`. nix-mm6.13 is a separate module.

**Not verified.** Nothing was applied. Explicit data source UIDs against live
Falcon state are untested. The Discord webhook secret belongs to nix-mm6.8.

## Frigate retention and root capacity (nix-mm6.17)

Keep Frigate on the root filesystem for now: Falcon exposes one physical disk,
and repartitioning it would reserve capacity without isolating disk failure.
Reduce motion recording retention from seven to four days, keeping 30 days for
alert and detection recordings. Deploy only after the owner approves losing
older motion-only footage. Frigate should expire recordings itself; do not
manually delete recording segments. Restoring the seven-day setting cannot
recover expired footage.

On 2026-12-23 (Falcon local time), read-only `findmnt -T /data`, `lsblk`, and
`df -h / /data` confirmed both paths still share root ext4: 916 GiB total,
649 GiB used, 220 GiB available (75% used in `df`). `du` measured 378 GiB of
recordings, 2.4 GiB of clips, and 74 MiB of exports. Recording file modification
times and allocated blocks put about 155 GiB in the four-to-seven-day bucket,
versus 27 GiB in the seven-to-thirty-day bucket. The 155 GiB is an upper bound
on immediate savings, not a forecast: some of those segments remain eligible
under the longer alert/detection policy, and recording volume varies. Total
Frigate media was still about 381 GiB, so do not attribute the increase in root
usage since D-1 to Frigate alone.

After approved deployment, verify both cameras still record and that retained
alert/detection footage remains playable. Recheck `df -h / /data` and
`sudo du -sh /data/frigate/data/*` after Frigate's cleanup has run, then again
a week later. If root space keeps falling despite cleanup, identify other
root consumers and revisit moving Frigate media to a dedicated disk.

For nix-mm6.9, scope Falcon's capacity alert to `mountpoint="/"`, not `/data`.
Use `node_filesystem_avail_bytes / node_filesystem_size_bytes` to measure space
available without using ext4's reserved blocks. Start with a warning below 25%
and critical below 15%, sustained for 15 minutes; tune after observing the
post-change baseline. Cover missing root metrics separately rather than treating
missing data as healthy. The host metrics story (nix-mm6.6) supplies these
series; the alert rule and notification verification belong to nix-mm6.9.

## Host, filesystem, systemd and container metrics (nix-mm6.6)

Module `hosts/modules/linux/shared/host-metrics` (`modules.hostMetrics`) runs
the nixpkgs node exporter (1.13.1) on `127.0.0.1:9100` and registers VM job
`node` (labels `host`/`instance`=`falcon`, `service=host`, `type=host`). Falcon
sets the critical unit list in `falcon.nix`; the module itself carries no
inventory. Disabling it removes the exporter and the scrape job.

Series for the alert rules in nix-mm6.9:

| Concern | Series |
| --- | --- |
| Free space / inodes / read-only | `node_filesystem_avail_bytes`, `node_filesystem_files_free`, `node_filesystem_readonly` for `mountpoint` `/` and `/boot` |
| Missing mount | `absent(node_filesystem_size_bytes{mountpoint="/boot"})` (a missing mount has no series) |
| Memory pressure / OOM | `node_memory_MemAvailable_bytes`, `node_pressure_memory_waiting_seconds_total`, `increase(node_vmstat_oom_kill[..])` |
| CPU / load | `node_load1/5/15`, `node_pressure_cpu_waiting_seconds_total`, `node_cpu_seconds_total` |
| Reboot | `node_boot_time_seconds` changes |
| Unit failure / restart | `node_systemd_unit_state{name,state}`, `node_systemd_service_restart_total`, `node_systemd_unit_start_time_seconds`, `node_systemd_system_running` for the listed units only |
| Containers | cAdvisor `container_*` with `name="<container>"` |

Constraints:

- `/data` is not a mount (D-1), so no `/data` series exists. Use `/`.
- Only listed critical long-running units are exported. Oneshots, timers and
  optional services are deliberately absent, so "unit missing" must not alert
  unless the unit is in the list. Use `node_systemd_system_running` for a
  generic degraded signal.
- Node exporter include patterns are unanchored. The module anchors them.
- **cAdvisor finding (runtime, read-only):** cAdvisor 0.61.1 resolves Podman
  container names (`name="frigate"`, `image=...`) without extra flags, but the
  old `labelmap` relabel overwrote `name` with the cgroup path, and every
  container was duplicated under `<cgroup>/`. The job now keeps the container
  name, falls back to the cgroup path for plain services, drops the duplicates,
  and stops exporting ~20 empty `container_label_*` labels
  (`--store_container_labels=false`). Dashboards or queries that matched
  `name=~"/machine.slice/libpod-.*"` must use container names after deploy.
- **Drift D-11 (runtime):** an `esphome` container (`modules.esphome`) runs on
  Falcon but has no row in the matrix above. nix-mm6.21/22 must classify it.

Tests (`host-metrics/tests`): enable/disable and neighbour independence,
loopback binding, anchored collector filters, a build-time run of the exporter
with the generated flags, and a vmagent-free VictoriaMetrics scrape of a fixture
that checks the cAdvisor relabelling. Not testable offline: the systemd
collector (needs the system bus) and live Falcon series; both need a deploy.

## Availability probes (nix-mm6.7)

Module `hosts/modules/linux/shared/availability-probes` (option
`modules.availabilityProbes`), registrations in `availability-probes/falcon-targets.nix`.
Enabled for Falcon in `falcon.nix`. Nothing was applied, so every row below is
**declared and built, not observed live**.

**Components.** Blackbox Exporter 0.30.0 (nixpkgs module, `127.0.0.1:9115`)
for HTTP, TCP banner and DNS; a small protocol exporter
(`protocol_exporter.py`, `127.0.0.1:9118`, `DynamicUser`, no capabilities) for
MySQL, MQTT and Frigate. VictoriaMetrics scrapes both through jobs
`probe-http`, `probe-tcp`, `probe-dns`, `probe-protocol` (30 s, 12 s scrape
timeout; every target has its own timeout, default 5 s). The jobs are added from
the probe module's own `scrape_configs` entries, so `victoriametrics.nix` is not
edited. Labels follow the shared contract (`host`, `service`, `instance=falcon`,
`type=probe`) plus `probe` (target key), `layer`, `kind`, `tier`. Scrape requests
name a configured target key and never an address, so the protocol exporter cannot
be steered at other hosts. No new listener leaves loopback.

**Failure semantics (what an alert in nix-mm6.9 should read).**

| Signal | Meaning |
| --- | --- |
| `up{job=~"probe-.*"} == 0` | The prober itself is down or unreachable. Says nothing about the service. |
| `probe_success == 0` (`probe-http/tcp/dns`) | The check failed. `probe_http_status_code`, `probe_failed_due_to_regex`, `probe_ssl_earliest_cert_expiry`, `probe_dns_lookup_time_seconds`, `probe_duration_seconds` say why. |
| `falcon_probe_success == 0` (`probe-protocol`) | Check failed. `falcon_probe_failed_stage{stage}` is one of `resolve` (dependency, e.g. `tailscale0` has no IPv4), `connect`, `handshake` (not the expected protocol), `auth`, `query`, `streams`. |
| `layer="proxy"` fails, `layer="backend"` passes for a `service` | nginx, DNS, TLS or certificate path. Not the backend. |
| `layer="backend"` fails | The application. Proxy failure follows as a consequence. |
| `falcon_probe_authenticated == 0` while success is 1 | Weaker check (see MQTT). |

Redirects are not followed and only listed status codes pass: Grafana's `/`
login 302 and any 401 are failures. Application proof comes from a body regex
(Grafana `"database": "ok"`, Home Assistant, Dagu, Harmonia `StoreDir`, VM/VL
`OK`, ...) or a protocol exchange. HTTPS probes verify certificates and
`fail_if_not_ssl`; expiry is `probe_ssl_earliest_cert_expiry` on every `proxy`
target (alert on days remaining, not on `acme-order-renew-*` failures alone).
The one exception is `omada-backend` (`loopbackSelfSigned`): the Omada
controller serves a self-signed certificate on loopback, and a module assertion
rejects the flag on non-loopback URLs. Its `omada-proxy` twin verifies TLS.

| Target key(s) | Layer | Check | Tier |
| --- | --- | --- | --- |
| `grafana-proxy/backend` | both | `/api/health` 200, body `"database": "ok"` | C2 |
| `ha-*` | both | `/` 200, body `Home Assistant` | C1 |
| `frigate-proxy` | proxy | `/` 200, body `Frigate` (login page) | C1 |
| `frigate-backend` | backend | go2rtc `:1984/api` 200 (already published, unauthenticated) | C1 |
| `frigate-streams` | backend | go2rtc `/api/streams`: each of `doorbell`, `doorbell-sub`, `backyard`, `backyard-sub` has a producer and a consumer | C1 |
| `vm-*`, `vl-*` | both | `/health` 200, body `OK` | C1 |
| `vt-backend` | backend | `:10428/health` | C2 |
| `dagu-*` | both | proxy `/` body `Dagu`; backend `:8091/api/v1/metrics` body `dagu_` | C1 |
| `harmonia-*` | both | `/nix-cache-info` body `StoreDir: /nix/store` | C2 |
| `omada-*` | both | `/` 200 | C2 |
| `ittools-*` | both | `/` 200, body `IT Tools` | C3 |
| `alloy-backend` | backend | `:12346/-/ready` | C1 |
| `ssh-backend` | backend | TCP 22, banner `SSH-2.0-` | C1 |
| `dns-resolver` | dns | `cache.kube-stack.org` A via `127.0.0.53` (resolved stub), NOERROR with an answer | C1 |
| `dolt-backend` | backend | MySQL greeting, login `root` with empty password (as the Dolt DAGs do), `SELECT 1`. Address taken from `tailscale0` at probe time | C1 |
| `mqtt-backend` | backend | MQTT 3.1.1 CONNECT/CONNACK on `127.0.0.1:1883` | C1 |

**MQTT justification.** Anonymous access is disabled and no monitoring user
exists. Without `credentialFile`, a CONNACK refusal is accepted as success and
`falcon_probe_authenticated` is 0: the broker itself answered MQTT and enforced
auth, which a proxy or a bare listener cannot fake. With `credentialFile`
(`user:password`, loaded via systemd `LoadCredential`, never in the Nix store or
config JSON) any non-zero CONNACK fails.

**Frigate.** `frigate-streams` also emits
`falcon_frigate_go2rtc_stream_{producers,consumers}{stream}` and the informational
`falcon_frigate_recording_newest_age_seconds{camera}` /
`falcon_frigate_recording_found{camera}`. Recording age is not a success
criterion: the pinned config retains recordings by motion, so a quiet camera has
no fresh segment. A camera whose stream lost its RTSP producer, or that Frigate
stopped consuming, fails the probe.

**Limitations and remaining steps.**

- Frigate's own stats (per-camera FPS, detector, recording write errors) need the
  authenticated API on 8971 (port 5000 is deliberately unpublished). Not done;
  needs a Frigate user and a runtime secret file.
- MQTT publish/subscribe needs a dedicated monitoring user (add an entry to
  `hosts/falcon/mosquitto/pwfile` in `passage` and re-apply, then set
  `credentialFile` on `mqtt-backend`).
- Dolt login with an empty password follows the repo's DAG convention; if Dolt
  rejects it the probe reports `stage="auth"`.
- Home Assistant API health beyond the login page needs a long-lived token.
  Not done.
- Body regexes (`Dagu`, `Frigate`, `IT Tools`, `Home Assistant`) and the go2rtc
  stream layout were written from upstream behaviour, not observed on Falcon. First
  deploy may need regex adjustments; the audit commands below show the live bodies.
- The exporter's `DynamicUser` may not read `/data/frigate/data/recordings`;
  that only affects the informational recording metrics.
- Targets are registered centrally in `falcon-targets.nix`, not by each service
  module. A service module that is disabled still has its target registered unless
  that target's `enable` is cleared (the module proves target removal, not
  automatic coupling to the service).
- Maintenance windows (MW-WEEKLY) make `frigate`, `ha`, `omada`, `ittools`
  probes fail briefly after 02:30/03:00. Suppression belongs to nix-mm6.9.

**Tests** (`availability-probes/tests`, run by `nix flake check` / `nix build
.#checks.x86_64-linux.module-hosts-modules-linux-shared-availability-probes-*`):
module assertions (disable removes jobs, units and exporters; one target
disabled leaves the rest; contract labels; loopback-only listeners; assertion
failures for non-loopback self-signed, undeclared proxy vhost, store-path
credentials, timeouts, duplicate endpoints; Falcon coverage), a protocol
exporter suite against fake MySQL/MQTT/go2rtc servers (healthy, login refused,
wrong protocol, closed port, silent server bounded by timeout, missing
interface, missing credential) and a Blackbox suite against loopback fixtures
(match, redirect, wrong body, 401, 404, closed port, banner). These prove
semantics on fixtures only.

**Live verification after deploy** (read-only):

```bash
B=http://127.0.0.1:9115/probe
ssh $FALCON "curl -s '$B?module=ha-backend&target=http://127.0.0.1:8123/' \
  | grep -E '^probe_(success|http_status_code)'"
ssh $FALCON 'curl -s "http://127.0.0.1:9118/probe?target=dolt-backend"'
ssh $FALCON 'curl -s "http://127.0.0.1:9118/probe?target=frigate-streams"'
Q='probe_success or falcon_probe_success'
ssh $FALCON "curl -s '$VM/api/v1/query' --data-urlencode 'query=$Q'"
Q='(probe_ssl_earliest_cert_expiry - time()) / 86400'
ssh $FALCON "curl -s '$VM/api/v1/query' --data-urlencode 'query=$Q'"
```

## Listener restrictions (nix-mm6.18)

- VictoriaMetrics (`8428`), VictoriaLogs (`9428`) and SNMP exporter (`9116`)
  bind to `127.0.0.1`. The metrics and logs HTTPS vhosts still proxy to their
  backends; Grafana datasource URLs are unchanged.
- Device syslog (`10514` and `10516`, TCP and UDP) permits local traffic and
  IPv4 traffic from `10.0.0.0/24` arriving on `enp1s0` for `10.0.0.50`. The
  interface, address and subnet were confirmed on Falcon. Devices keep their
  existing destination and format; if the LAN addressing changes, update the
  filter alongside the device destinations. Syslog is not authenticated;
  hosts on the permitted LAN can still submit entries.
- VictoriaTraces (`10428`) keeps its wildcard bind so local Grafana and remote
  OTLP relays can use loopback and Tailscale without a fixed tailnet address.
  Ingress is limited to `lo` and `tailscale0`, in addition to the existing
  systemd address allowlist.

The `inet falcon_ingestion` nftables table drops only the listed ingestion
traffic. It does not enable the general NixOS firewall or flush unrelated
rules. The D-8 snapshot above predates these changes; Dagu is outside this
listener change.

**Read-only verification after an approved Falcon deploy:**

1. On Falcon, inspect `ss -ltnup`, `sudo nft list table inet falcon_ingestion`
   and `systemctl is-active nftables alloy victoriatraces`. Expect loopback
   binds for `8428`, `9428` and `9116`; the filtered sockets may still appear
   wildcard-bound. Check `/health` on the three local Victoria backends and
   `/metrics` on the local SNMP exporter.
2. From a LAN client, attempt direct TCP connections to Falcon's LAN address
   on `8428`, `9428`, `9116` and `10428`; none should connect. From an authorized
   tailnet client, verify `http://falcon:10428/health` succeeds but the three
   loopback-only ports and both syslog TCP ports are unreachable.
3. Verify `/health` on `https://metrics.kube-stack.org` and
   `https://logs.kube-stack.org`, then query the three Victoria datasources in
   Grafana and check `up{job=~"victorialogs|snmp-exporter"}` in VictoriaMetrics.
4. Confirm normal device traffic still produces fresh `job:syslog*` records in
   VictoriaLogs. Compare timestamps against the rollout so historical entries
   are not mistaken for successful delivery. Check the nftables drop counters
   for blocked traffic; a UDP send returning success is not evidence of
   delivery.

## Discord notifications (nix-mm6.8)

Owned by `grafana/fragments/notifications.nix` (options under
`modules.grafanaDiscordNotifications`, enabled by default) and
`grafana/templates/discord.tmpl`. Rules stay in their own fragments.

**Rule contract.** Alerts carry labels `host`, `service`, `severity`
(`critical|warning|info`) and annotations `summary` (required), `runbook_url`,
`logs_query` (a LogsQL filter; the message links Grafana Explore on
VictoriaLogs from 30 min before the alert started to now, or to 5 min after it
resolved) and optionally `__dashboardUid__`/`__panelId__` for dashboard and
panel links. Message text comes only from labels, annotations and the rule
value; raw log lines are never relayed.

**Routing.** One policy tree (only this fragment may provision policies),
grouped by `host, service, alertname`. Timers:

| Route | group_wait | group_interval | repeat |
| --- | --- | --- | --- |
| default | 30s | 5m | 12h |
| `severity=critical` | 10s | 2m | 4h |
| `severity=warning` | 1m | 10m | 12h |
| `severity=info` | muted always (visible in Grafana, never sent) | | |

Resolved notifications are sent (`disableResolveMessage = false`). Warning and
info follow `maintenanceWindows` (Grafana time intervals, default none);
critical is never muted by them. Ad-hoc maintenance uses a Grafana silence on
`host`/`service`; silences survive restarts in the Grafana database.

**Secret.** `passage` entry `hosts/falcon/grafana/discord-webhook` is copied by
a NixOS activation script to `/var/lib/grafana/secrets/discord-webhook`
(grafana:grafana, 0400, rewritten only when it changes). The contact point holds
only `$__file{...}`, so the URL is in neither the Nix store nor the generated
YAML; Grafana stores it encrypted and the API and logs show `<redacted>`.

**Missing secret.** Grafana refuses to start when a `$__file{}` target is
missing (verified: provisioning fails and the whole service stops), so
activation writes `https://webhook-not-provisioned.invalid/` and warns on
stderr. Grafana then starts, and each notification attempt logs
`Notify for alerts failed ... no such host` and the failure shows in
Alerting > Contact points. Nothing is sent.

**Rotation.** `passage edit hosts/falcon/grafana/discord-webhook`, then
`make falcon/apply`. Activation rewrites the file; the
`grafana-discord-webhook.path` unit then runs `systemctl try-restart grafana`
(Grafana reads the file only while provisioning). Revoke the old webhook in
Discord.

**Failure, retry and rate limits.** Grafana's Alertmanager retries only
retryable HTTP errors and drops the notification after its retry window; the
next group flush (`group_interval`) tries again while the alert still fires, and
`repeat_interval` re-sends. Discord answers 429 with `Retry-After` per webhook
(about 5 messages / 2 s); grouping keeps volume low and Grafana truncates
messages to Discord's 2000 characters. A permanently failing webhook
therefore shows as repeated warn logs and a `lastNotifyAttemptError` in
Alerting > Contact points, not as a lost alert in Grafana.

**Mentions.** The Grafana Discord integration cannot set `allowed_mentions`.
Every label, annotation and value is passed through `reReplaceAll "@" "@\u200b"`
in the template, which breaks `@everyone`, `@here` and `<@id>` pings from
untrusted fields. Links and fixed text are not user-controlled. Keep
`$` out of the template: Grafana expands it in provisioning files.

**Limits.** Grafana's own `grafana_alertstate` alerts (no data / error) have no
`severity` label and use the default route. Link hosts come from `externalUrl`
(also sets `root_url`).

**Verification.** Flake checks `module-hosts-modules-linux-shared-grafana-check-notification-probe`
(real Grafana plus a mock Discord receiver: grouping, resolved, repeat, silence,
info muting, mention neutralisation, redaction, missing/placeholder webhook) and
`...-check-activation-probe` (provisioning, no rewrite, rotation, missing entry).
Neither contacts Discord. The first live send, after `passage insert
hosts/falcon/grafana/discord-webhook` and `make falcon/apply`, is a manual
step needing approval.

## External dead-man switch (nix-mm6.13)

Module: `hosts/modules/linux/shared/external-heartbeat/`
(`modules.externalHeartbeat`, enabled on falcon). Falcon pings Healthchecks.io
every minute from a systemd timer. Healthchecks.io owns alert delivery, so a
Discord notification does not depend on Falcon's Grafana, DNS, or storage.
The same service already backs the backup DAG pings, so no new vendor is
introduced.

| Check | Ping condition | Detects |
| --- | --- | --- |
| `falcon-host` | Every run | Power loss, host crash, internet loss, timer or systemd failure |
| `falcon-grafana` | `grafana_alerting_rule_evaluations_total` advanced since the last run | Grafana down or hung, rule scheduler stopped |

**Not detected.** Tailnet-only loss and LAN or ingress reachability: the ping
is outbound over the public internet, and Healthchecks.io cannot reach private
endpoints. Add an inbound probe from a host outside the LAN only after an
approved public endpoint exists.

**Watchdog rule.** `grafana/fragments/external.nix` provisions an always-true
rule, `grafana: watchdog` (severity `info`, muted by the notification policy),
so the evaluation counter advances without any other rules. The counter resets
when Grafana restarts, so any change counts as progress, and a missing metric
counts as unhealthy. `modules.grafanaExternalWatchdog.enable` removes the rule.

**External setup (manual, owner: repo owner).**

1. In Healthchecks.io, create `falcon-host` (period 2 min, grace 3 min) and
   `falcon-grafana` (period 5 min, grace 5 min). Free tier covers both.
2. Add the Discord integration to both checks (Healthchecks.io's own
   integration, so delivery works while Falcon is down).
3. Store each ping URL with `passage insert` at
   `hosts/falcon/external-heartbeat/host-url` and `.../grafana-url`.
4. `make falcon/apply` (the activation script writes
   `/var/lib/external-heartbeat/env`, mode 0600).

Rotation: regenerate the check's ping URL in Healthchecks.io, update the
passage entry, re-apply. An unset entry only disables that check and logs a
warning.

**Verification status.** Flake checks
`module-hosts-modules-linux-shared-external-heartbeat-*` and the Grafana suite
pass. On falcon (2026-12-23): the counter advanced and the Grafana ping was
sent. With Grafana stopped for about 3 minutes, the Grafana ping was withheld
while the host ping continued. After restart the ping resumed. Not tested:
Healthchecks.io dashboard state and Discord delivery, host power loss, internet
loss.

## Secrets out of plaintext and rotation decision (nix-mm6.19)

The plaintext SNMP community strings (`snmp-exporter.nix`), Mosquitto password
hash (`mosquitto.nix`), and `admin` password hash (`users/admin.nix`) have been
removed from the repository and Nix store and replaced with `passage`-backed
activation scripts (matching `grafana`, `harmonia`, `external-heartbeat`, and
`smartd`).

| Module | Passage entry (`hosts/<host>/...`) | Runtime path | Mode / Owner | Reload on change |
| --- | --- | --- | --- | --- |
| `snmp-exporter.nix` | `snmp-exporter/trendnet-switch-v2`, `snmp-exporter/omada-eap-v2`, `snmp-exporter/ucg-v2` | `/var/lib/snmp-exporter/env` | `0600` `root:root` | `snmp-exporter-secrets.path` -> `restart prometheus-snmp-exporter.service` |
| `mosquitto.nix` | `mosquitto/pwfile` | `/var/lib/mosquitto/pwfile` (bind-mounted `:ro`) | `0400` `1883:1883` | `mosquitto-secrets.path` -> `try-restart podman-mosquitto.service` |
| `users/admin.nix` | `users/admin/password-hash` | `/var/lib/user-secrets/admin-password-hash` | `0400` `root:root` | Runs before `users` activation (`users.deps`) |

- **`snmp-exporter.nix`** keeps `${SNMP_COMMUNITY_*}` placeholders in the
  Nix-store YAML and renders `/run/snmp-exporter/config.yml` (mode `0600`,
  service user) at each start. `--config.expand-environment-variables` cannot do
  this: it expands only `username`, `password` and `priv_password`, so a
  `community` placeholder is sent literally and every scrape times out. All
  three entries are required: one missing or empty value stops the exporter.
- **`mosquitto.nix`** creates an empty `0400` file if the passage entry is
  absent on a fresh host so the container bind mount never fails (with
  `allow_anonymous false`, this fails closed), and preserves an existing file if
  a subsequent activation cannot read `passage`.
- **`users/admin.nix`** uses `hashedPasswordFile`. SSH key login
  (`PasswordAuthentication = false`) and passwordless `wheel` sudo remain
  unaffected if the entry is not yet provisioned.

**Provisioning on Falcon.**

1. Activation reads Falcon's own clone of the store (`/root/.passage/store`).
   After `passage insert` and `git push` from the workstation, run
   `sudo git -C /root/.passage/store pull --ff-only` on Falcon, then
   `make falcon/apply` (automating this: nix-rh5).
2. Build `mosquitto_passwd` hashes with the broker's own image
   (`podman run docker.io/eclipse-mosquitto:2.0.23 mosquitto_passwd ...`), not
   with nixpkgs mosquitto 2.1.x.

**Rotation decision.** Because all three sets of values remain in Git history,
**rotation is recommended** for every exposed credential rather than rewriting
repository history:

1. **SNMP communities (medium priority, LAN-only read-only):** generate new
   community strings on the TrendNet switch (`10.0.0.2`), Omada EAPs
   (`10.0.0.104`, `10.0.0.109`), and UCG-Max (`10.0.0.1`, where SNMP is not yet
   enabled per D-3); store them in `hosts/falcon/snmp-exporter/*` via
   `passage insert`, then run `make falcon/apply`.
2. **Mosquitto password (high priority, C1 broker):** generate a new password,
   update `hosts/falcon/mosquitto/password` (used by Frigate), generate a new
   `mosquitto_passwd` hash line for `hosts/falcon/mosquitto/pwfile`, update
   Home Assistant's MQTT integration password, and run `make falcon/apply`.
3. **`admin` password hash (high priority, sudo/console account):** generate a
   fresh SHA-512 hash with `mkpasswd -m sha-512`, store it at
   `hosts/falcon/users/admin/password-hash` (and `hosts/home-server/...` if
   `home-server` is still deployed), and run `make falcon/apply`.
   *Follow-up note:* `hosts/modules/linux/users/vince.nix` (workstation/VM
   hosts, outside Falcon scope) still contains the same legacy password hash and
   should be migrated and rotated separately.

**Verification status.** Flake checks
`module-hosts-modules-linux-assertions` and
`module-hosts-modules-linux-check-secrets-activation-probe` (including
a real `snmp_exporter` scrape of `snmpd` using the rendered config) and the
`falcon` NixOS configuration build pass. Provisioning the `passage` entries,
rotating credentials on devices/clients, and running `make falcon/apply` remain
manual operator steps.

## Audit alerting (nix-ap8.4)

Owned by `grafana/fragments/audit.nix` (`modules.grafanaAuditAlerts`, enabled
on Falcon with `expectedHosts = ["falcon" "v"]`). Per ADR 0012, rules run as
Grafana-managed alerts directly against VictoriaLogs rather than deploying
`vmalert` and Alertmanager, and route through the shared `falcon-discord`
contact point (`notifications.nix`).

**Private tenant data source.** Audit records are shipped into VictoriaLogs
tenant `AccountID: 1, ProjectID: 0` (`audit-ingest` on TCP 19428) while the
public `logs.kube-stack.org` proxy pins tenant `0:0`. The fragment provisions a
dedicated `VictoriaLogs Audit` data source (`uid = "victorialogs-audit"`)
pointing at loopback `http://127.0.0.1:9428` with `multitenancyHeaders` set to
`1:0`. Discord `[Logs]` links honor an optional `logs_datasource` annotation so
audit alerts open Grafana Explore on `victorialogs-audit`.

**Alert rules, severity, and expected baseline noise.** All rules live in
folder `Falcon Security` (group `audit-security`, evaluated every 1 m,
`execErrState = Error`). Event rules use a 15 m window (`eventWindowSeconds =
900`, `for = 0s`, `noDataState = OK`); silent-host rules use a 60 m window
(`silentHostWindowSeconds = 3600`, `for = 5m`, `noDataState = Alerting`) and
ungrouped `stats count()` so zero events return `0` rather than an empty group.

| UID | Rule | Severity | Trigger | Expected baseline noise |
| --- | --- | --- | --- | --- |
| `audit-privilege-failure` | `auditd: sudo/su failure` | `warning` | `> 0` failed `USER_AUTH`/`USER_CMD`/`USER_ACCT` for `sudo`/`sudoedit`/`su` or `audit_key=privilege_exec` with `success=no` in 15 m | Near-zero on `falcon` (passwordless `wheel` sudo); occasional mistyped password on workstation `v`. Raise threshold during `nix-ap8.5` if typos are noisy. |
| `audit-ssh-change` | `auditd: ssh authorized_keys or sshd config changed` | `critical` | `> 0` `type=PATH` (`CREATE`/`NORMAL`/`DELETE`) on `/etc/ssh/*`, `sshd_config`, or `authorized_keys` in 15 m | Zero at steady state (`known_hosts` is excluded); expected during `make host/apply` if SSH config changes. |
| `audit-systemd-unit-created` | `auditd: new systemd unit or timer` | `warning` | `> 0` `type=PATH` `nametype=CREATE` for `*.{service,timer,socket,path}` under watched persistence paths in 15 m | Zero at steady state; expected during `nixos-rebuild switch` / deploys when unit symlinks are recreated. |
| `audit-kernel-module` | `auditd: kernel module loaded or unloaded` | `warning` | `> 0` `audit_key=kernel_module` syscalls in 15 m | Expected at boot and occasionally on USB hotplug, container start, or nftables reload; near-zero on steady-state `falcon`. |
| `audit-config-or-stopped` | `auditd: config changed or daemon stopped` | `critical` | `> 0` `audit_key=audit_config`, `CONFIG_CHANGE`, `DAEMON_END`, `DAEMON_ABORT`, `DAEMON_CONFIG`, or `SERVICE_STOP` for `auditd` in 15 m | Fires on reboot (`audit-rules-nixos` loading rules and shutdown) and deploys that change audit rules; `DAEMON_ROTATE` is excluded. |
| `audit-backlog-lost` | `auditd: backlog or daemon lost events` | `critical` | `> 0` `DAEMON_ERR`, `audit_lost=[1-9]`, `backlog limit exceeded`, `kauditd hold queue overflow`, or `dropping event` in 15 m | Zero normally; any hit indicates lost audit visibility and needs `backlogLimit` or disk-space investigation. |
| `audit-silent-host-<h>` | `auditd: silent host (<h>)` | `warning` | `< 1` audit events from host `<h>` in 60 m (`for = 5m`) | Zero on always-on `falcon` (`external-heartbeat` and timers emit periodic records); may fire on workstation `v` while powered off or suspended — tune window in `nix-ap8.5`. |

**Known gap.** Kernel `audit_lost` / `backlog limit exceeded` messages are
emitted via `printk` (kernel journal) rather than `/var/log/audit/audit.log`
because the audit netlink queue is full when they occur. Because `audit.alloy`
currently reads `/var/log/audit/audit.log` only (keeping Alloy's permissions
scoped to `alloy-audit` without adding `systemd-journal` on `v`),
`audit-backlog-lost` catches `DAEMON_ERR` in `audit.log` today and is ready for
kernel `audit_lost` lines once kernel audit messages are collected.

**Verification.** Flake checks
`module-hosts-modules-linux-shared-grafana-assertions` and
`module-hosts-modules-linux-shared-grafana-check-audit-alert-probe` (real
VictoriaLogs + Grafana evaluating all 8 provisioned rules against tenant `1:0`
fixtures, verifying positive triggers, `known_hosts`/`DAEMON_ROTATE` negative
controls, tenant `0:0` isolation, and silent-host detection). Live firing on
Falcon awaits deploy (`make falcon/apply`) and the 1-week review in `nix-ap8.5`.
