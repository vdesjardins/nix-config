# Falcon Log Delivery Audit

End-to-end audit of every Falcon log stream from its source through Alloy into
VictoriaLogs (epic `nix-mm6`, story `nix-mm6.3`). It builds on the service IDs
(`SVC-*`) in [FALCON_MONITORING.md](./FALCON_MONITORING.md). Remediation is out
of scope here and lives in the sibling stories named in each row.

## Bottom line

Only **two** Falcon stream families reach VictoriaLogs today: the `dagu.service`
journal (`{job="dagu"}`) and syslog received on UDP/TCP 10514 and 10516. Every
container's stdout, every other systemd unit, nginx access logs, and every
application file log are **not delivered**. Configuration coverage and observed
ingestion agree on this; nothing is inferred from configuration alone.

- Podman's log driver is `journald` for all five containers, so application
  stdout is in the journal under `_SYSTEMD_UNIT=podman-<name>.service` with
  `CONTAINER_NAME=<name>`. Alloy's only journal match is `dagu.service`, so none
  of it is collected. The `podman-*.service` wrapper and the container stdout
  are the same unit and the same journal stream. There is no separate wrapper
  log to confuse with application output.
- The Omada syslog listener works for RFC 3164 over UDP but **parses and drops**
  the traffic the real device sends (21 parse errors, 0 real entries). See
  LOG-SYSLOG-OMADA.
- nginx access logs and the Dagu step logs sit behind permissions the Alloy
  service user cannot satisfy.

## Evidence model

| Tag | Meaning |
| --- | --- |
| **observed** | Read-only command against the live host (`ssh admin@10.0.0.50`). Sink queries ran against VictoriaLogs on the same host. |
| **marker** | A harmless unique marker string was sent at the source and queried at the sink. |
| **declared** | Read from the repository only. |
| **unverified** | Not observed. The command that would verify it is listed. |

- Snapshot: 2026-12-22 16:57 UTC, repository `2cc7b2f1`. The running closure is
  not guaranteed to equal `HEAD` (drift D-2 in the inventory), so the
  collector configuration was read from the **running** unit, not the repository
  only. The running `alloy` is `grafana-alloy-1.22.1` started with
  `--server.http.listen-addr=127.0.0.1:12346`, `DynamicUser=true` and
  `SupplementaryGroups=systemd-journal`. Its config matches the repository file.
- All sink queries use the VictoriaLogs LogsQL HTTP API on
  `http://127.0.0.1:9428/select/logsql/query` from the host, `start=7d` unless
  stated.
- No production fault was injected. The only writes were four marker lines
  (`nixmm63-audit-<epoch>-*`) sent with `logger`: one to the journal and one to
  each syslog listener (10516 UDP RFC 3164, 10514 UDP RFC 5424, 10514 TCP
  RFC 5424).
- No secrets, environment files or unredacted log bodies are recorded. The
  sink also contains unrelated telemetry from workstation OTLP clients. It was
  excluded from this document.

## Pipeline as running

```text
journald (/var/log/journal, 3.9 GiB, oldest 2026-11-09)
  └─ loki.source.journal "dagu" (dagu.service only) ────────────┐
syslog UDP+TCP :10514 (rfc5424) ─ loki.process "syslog" ───────┤
syslog UDP+TCP :10516 (rfc3164, Omada) ─ loki.process "syslog" ┤
                                                               ├─▶ VictoriaLogs
OTLP http 127.0.0.1:4318 ─ otelcol batch ─ otlphttp ───────────┘
```

Loki sources use `/insert/loki`; OTLP uses `/insert/opentelemetry`.

There are no `loki.source.file`, `local.file_match`, or container sources.

## Per-stream results

Columns: **ID**, **Source** (path, unit, driver), **Collector** (Alloy path and
filter), **Sink query** (LogsQL, 7 d), **Latest / count**, **Status**.

Status values: `VERIFIED` (source and sink observed), `PARTIAL` (arrives but
degraded), `MISSING` (source exists, no collector), `BLOCKED` (collector would
fail on permissions), `UNVERIFIED`, `EXCLUDED`.

| ID | Service | Source | Collector | Sink query | Latest / count | Status |
| --- | --- | --- | --- | --- | --- | --- |
| LOG-DAGU-JOURNAL | `SVC-DAGU` | journal `_SYSTEMD_UNIT=dagu.service` (daemon log, `level=INFO …` logfmt) | `loki.source.journal.dagu`, labels `job=dagu unit=dagu.service` | `{job="dagu"}` | 2026-12-22T16:16:33.556Z (= journal `11:16:33-05:00`); 1023 rows; first 2026-12-15T17:51Z | **VERIFIED** (existing history; timestamps match the journal) |
| LOG-DAGU-STEPS | `SVC-DAGU`, `SVC-JOBS` | `/var/lib/dagu/logs/**` (921 files, 5.2 MiB, newest 2026-12-22 03:15) plus ad hoc `/var/lib/dagu/*.log` | none | `job:dagu` returns daemon logs only | n/a | **MISSING + BLOCKED**: `/var/lib/dagu` and `logs` are `750 admin:users`. `alloy` cannot read them (observed with `test -r` as the alloy UID). The daemon journal does not contain step output |
| LOG-DOLT | `SVC-DOLT` | journal `dolt-beads.service`, `--loglevel warning`, logfmt | none | `unit:dolt-beads.service` | 0 rows. Source: 3 warnings on 2026-12-20, so the source is quiet by design | **MISSING** |
| LOG-DOLT-BACKUP | `JOB-BACKUP-DOLT` | Dagu step logs (see LOG-DAGU-STEPS). `/var/backups/dolt-beads` has `snapshots/` and `env`, no log files | none | none | n/a | **MISSING** (same blocker as LOG-DAGU-STEPS). The backup DAG failure signal today is the Discord webhook, not logs |
| LOG-BACKUP-OTHER | `JOB-BACKUP-HA`, `JOB-BACKUP-OMADA`, atuin backup | Dagu step logs (`/var/lib/dagu/logs/backup-*`) | none | none | n/a | **MISSING** (same blocker) |
| LOG-HA-STDOUT | `SVC-HA` | journal `podman-home-assistant.service`, `CONTAINER_NAME=home-assistant`, driver `journald` | none | `CONTAINER_NAME:*` and `_msg:homeassistant` | 0 rows. Source latest 2026-12-22T11:36:06-05:00 (WARNING line) | **MISSING**. Source is low volume (about 1 line per hour). Lines carry ANSI colour escapes (observed), so they need stripping before severity parsing |
| LOG-HA-FILE | `SVC-HA` | `/data/home-assistant/config/home-assistant.log` (10.8 KiB, `644 root`, plus `.1`, `.fault`) | none | none | n/a | **MISSING**. File is readable by alloy and carries the **same** WARNING/ERROR lines as stdout (observed). Collecting both duplicates. Stale `config.old/` and `config.berry/` copies are not live and are excluded |
| LOG-FRIGATE-STDOUT | `SVC-FRIGATE`, `SVC-GO2RTC`, `SVC-FFMPEG` | journal `podman-frigate.service`, `CONTAINER_NAME=frigate`, about 61 lines per hour. Contains s6 prefixed app lines and nginx access lines | none | `CONTAINER_NAME:*` | 0 rows. Source latest 2026-12-22T11:56:22-05:00 | **MISSING**. About 60 lines per hour are probe noise (`"" 400` access lines every minute from a local health check) |
| LOG-FRIGATE-FILE | `SVC-FRIGATE` | in-container `/dev/shm/logs/{frigate,go2rtc,nginx,certsync}/current` (tmpfs, s6-log) | none | none | n/a | **EXCLUDED as a file source**. The tmpfs is container-internal, not bind-mounted, and mirrors what s6 prints to stdout (the `frigate` app line in `current` matches the journal). Use LOG-FRIGATE-STDOUT. ffmpeg child output appears only if a camera logs at that level (unverified, A-11) |
| LOG-OMADA-STDOUT | `SVC-OMADA` | journal `podman-omada.service`, `CONTAINER_NAME=omada` | none | `unit:podman-omada.service` | 0 rows. Source: about 2400 lines in the last hour, mostly `TokenBucket` INFO lines | **MISSING**. Highest-volume source. The message prefix timestamp is UTC (`12-22-2026 16:57:05`) while the journal timestamp is local. Use the journal timestamp |
| LOG-OMADA-FILE | `SVC-OMADA` | `/data/omada/logs/server.log` (7 MiB, `644`, rotates daily to `server_<date>_1.log.gz`), `mongod.log` (4.4 MiB, `600`, 52 MiB rotations) | none | none | n/a | **MISSING**. `server.log` is readable by alloy and duplicates stdout (same format). `mongod.log` is `600` owned by UID 508 and is **BLOCKED** for alloy (observed) |
| LOG-MOSQUITTO | `SVC-MQTT` | journal `podman-mosquitto.service`, `CONTAINER_NAME=mosquitto`. Lines have epoch-second prefixes (`1797953891: …`) | none | `CONTAINER_NAME:*` | 0 rows. Source latest 2026-12-22T11:38:13-05:00, a periodic "Saving in-memory database" line every 30 minutes | **MISSING** |
| LOG-ITTOOLS | `SVC-ITTOOLS` | journal `podman-it-tools.service` (nginx startup notices) | none | `CONTAINER_NAME:*` | 0 rows. Source latest 2026-12-21 (restart) | **MISSING**, low value (C3) |
| LOG-NGINX-ERROR | `SVC-NGINX` | journal `nginx.service` (`error_log stderr`). About 276 lines in the last hour, such as upstream `connect() failed (111: Connection refused)` | none | `nginx` | 0 rows | **MISSING**. This is a live, actionable error stream with no destination |
| LOG-NGINX-ACCESS | `SVC-NGINX`, `SVC-VHOSTS` | `/var/log/nginx/access.log` (28 MiB, `640 nginx:nginx`, dir `750 nginx:nginx`, logrotate weekly with 14 archives) | none | none | n/a | **BLOCKED**: alloy is not in group `nginx` (observed `test -r` fails). Needs a group or `ReadOnly` ACL, not just a collector. Contains client IPs and request URLs (redaction, see below) |
| LOG-SYSLOG-5424 | external devices | UDP/TCP 10514, RFC 5424 | `loki.source.syslog.receiver` | `{job="syslog"}` | marker `…-syslog5424-udp` and `…-syslog5424-tcp` returned 1 row each, with labels `job=syslog host=falcon level=notice syslog_app=…`. No device traffic in 7 d | **VERIFIED by marker only**. Listener and labels work. No real sender is configured (unverified) |
| LOG-SYSLOG-OMADA | `SVC-OMADA` devices | UDP/TCP 10516, `raw` (see fix note) | `loki.source.syslog.receiver_omada` | `{job="syslog-omada"}` | marker `…-syslog3164-udp` returned 1 row (`job=syslog-omada`). Real device traffic: 0 rows in 7 d, **21** `loki_source_syslog_parsing_errors_total`, 12 warn lines in 24 h: `expecting a sequence number (from 1 to max 255 digits) [col 5]` | **PARTIAL / BROKEN for real traffic**. That error is the octet-counting framing check. The sender is using a framing the receiver does not accept. Tracked in `nix-mm6.16`. Root cause (captured on the wire, UDP from the Omada container `10.88.0.19`): the controller sends `<142>1 2026-12-22 17:43:05 home-Default - - - message`, an RFC 5424 shape with a non-RFC3339 timestamp, so neither `rfc3164` nor `rfc5424` parses it. Fix: `syslog_format = "raw"` (needs `--stability.level=experimental`) plus an `omada_parsing` regex. Verified by the `alloy` module check against a synthetic datagram of that shape; live ingestion is **unverified** until deployed (`job:syslog-omada` in LogsQL) |
| LOG-JOURNAL-SYSTEM | `SVC-SSH`, `SVC-TAILSCALE`, `SVC-NETWORK`, `SVC-NIX`, `SVC-VM`, `SVC-VL`, `SVC-GRAFANA`, `SVC-ALLOY`, `SVC-HARMONIA`, `SVC-ACME`, `SVC-SNMPEXP`, `SVC-CADVISOR`, `SVC-PODMAN`, kernel, sshd | journald. Last-hour volume: `nix-daemon` 3399, `prometheus-snmp-exporter` 848, `nginx` 276, `victoriametrics` 240, `tailscaled` 178, `grafana` 48, `sshd` 22 | none | `unit:*` other than dagu | 0 rows | **MISSING**. Alloy can read the journal (`SupplementaryGroups=systemd-journal`, observed readable) |
| LOG-JOURNAL-MARKER | any | `logger -t nixmm63-audit …` to journald | none | `nixmm63-audit-…-journal` | source: 1 line present. Sink: **0** rows after 20 s | **VERIFIED as not delivered**. Direct source-vs-sink comparison for the general journal path |
| LOG-ALLOY | `SVC-ALLOY` | journal `alloy.service` | none | `unit:alloy.service` | 0 rows | **MISSING**. The only place a pipeline fault shows (12 syslog parse warnings in 24 h) is not itself in VictoriaLogs |
| LOG-OTLP | local clients | OTLP 127.0.0.1:4318 | `otelcol.receiver.otlp.local` | `service.name:*` | active (workstation telemetry; excluded) | Not a Falcon service log. **EXCLUDED** |
| LOG-VL-SELF | `SVC-VL`, `SVC-VM`, `SVC-VT` | journald | none | `unit:victorialogs.service` | 0 rows | **MISSING** (same as LOG-JOURNAL-SYSTEM). A VictoriaLogs outage cannot be diagnosed from VictoriaLogs |

## Cross-cutting findings

### Retention, rotation and capacity

| Item | Observed | Implication |
| --- | --- | --- |
| VictoriaLogs retention | `-retentionPeriod=1w`. The log shows daily partition removal (`partitions/20261213` scheduled for deletion on 2026-12-21) | Retention works. 7 days of history is a hard ceiling for investigations. |
| VictoriaLogs size | 21 MiB on disk, 750 Loki rows and about 20.6 k OTLP rows ingested since last start | Adding the container journals multiplies volume: Omada alone is about 2400 lines per hour (about 400 k per week). Plan volume and noise filtering in nix-mm6.4 before enabling it. |
| `-maxBackfillAge=1h` | `vl_rows_dropped_total{reason="too_small_timestamp"}` is 0 | Nothing dropped so far. Any outage of Alloy or VictoriaLogs longer than 1 h loses the older rows on catch-up. This is a **silent** loss. It matters for Alloy restarts over a weekly deploy or the Monday 02:00-03:30 window. |
| journald | `/var/log/journal`, 3.9 GiB, oldest entry 2026-11-09 (43 days). No size cap declared (`Audit=keep` only), so systemd's default cap applies | Journald holds six times more history than VictoriaLogs, so it is the real fallback record. It is near its default cap of 4 GiB, so it rotates by size, not by age. |
| nginx access log | logrotate weekly, 14 archives (`access.log.14.gz`) | Rotation is handled. A file collector must follow rotation. |
| Omada | `server.log` rotates daily to `.gz`. `mongod.log` rotates by size at 52 MiB and rotations are kept uncompressed in `/data/omada/logs` (188 entries) | Only the current files are collection candidates. |
| Alloy positions | `/var/lib/private/alloy/data-alloy` exists | The journal cursor survives restarts. First start without a cursor reads at most the default `max_age` (7 h, documented default, not re-verified for the pinned version). |

### Permissions (Alloy runs as a `DynamicUser`)

| Path | Mode | Alloy can read |
| --- | --- | --- |
| `/var/log/journal` | system | yes (`systemd-journal`) |
| `/data/home-assistant/config/home-assistant.log` | `644` | yes |
| `/data/omada/logs/server.log` | `644` | yes |
| `/data/omada/logs/mongod.log` | `600` UID 508 | **no** |
| `/var/log/nginx/access.log` | `640 nginx:nginx`, dir `750` | **no** |
| `/var/lib/dagu/logs`, `/var/lib/dagu/data` | `750 admin:users` | **no** |
| `/var/lib/frigate` | not `o+r` | **no** (and holds no logs of interest) |

### Timestamp handling

- Journal sources use the journal's realtime timestamp: the Dagu row
  `16:16:33.556Z` equals the journal's `11:16:33-05:00`. This is correct and
  independent of message text.
- Syslog rows get a collector timestamp. The marker rows landed at the send
  time. Whether Alloy honours the message timestamp for these listeners was
  not tested (the markers were sent immediately). Treat syslog `_time` as
  receipt time unless proven otherwise.
- Some sources carry misleading text timestamps: Omada's message prefix is UTC,
  Mosquitto uses epoch seconds, HA and Frigate use local time. A file
  collector must either use the line timestamp with an explicit timezone, or the
  read time. The journal path avoids this.

### Duplicate collection risk

| Pair | Duplicate? | Decision input for nix-mm6.5 |
| --- | --- | --- |
| HA stdout (journal) and `home-assistant.log` | **Yes**, same lines (observed) | Collect one. Prefer stdout via the journal unless file-only fields are needed. |
| Omada stdout and `server.log` | **Yes**, same format | Prefer stdout. Add `mongod.log` only if wanted (needs permissions). |
| Frigate stdout and `/dev/shm/logs/*/current` | **Yes**, tmpfs mirror | Stdout only. |
| nginx error (journal) and nginx access file | No, different streams | Both are needed. |
| Dagu daemon (journal) and Dagu step logs | No, different streams | Both are needed. |
| Any `podman-*.service` lines and container stdout | Same stream | One journal match covers both. Do not collect `CONTAINER_NAME` and `_SYSTEMD_UNIT` separately. |
| Syslog 10514 and journal | No overlap today | Keep both. |

### Redaction needs

None of this is applied today because nothing is collected. Before collection:

- **nginx access logs**: client IPs and full request URLs, which can carry query
  tokens. Frigate and Home Assistant API paths may carry tokens.
- **Home Assistant**: logs can carry entity IDs, device identifiers and
  login-attempt source IPs (observed in a WARNING line).
- **Omada / mongod**: device MAC addresses and client names. The Omada
  regex stage in the repository keeps identifiers as structured metadata, not
  labels. That is the right shape.
- **Dagu step logs**: DAG steps run with `/var/lib/dagu/env` and
  `discord.env`. A step that echoes an environment or a webhook URL leaks it
  into a file. Scan or filter before shipping them.
- **Journals of any unit**: ANSI colour escapes (HA) must be stripped. Secrets
  in command lines (`nix-daemon`, `nixos-rebuild`) are out of scope for this
  story but need review before nix-mm6.4 collects `nix-daemon`.

## Gaps and where they are tracked

| Gap | Status | Tracked in |
| --- | --- | --- |
| Container stdout and general journal not collected | open | `nix-mm6.4` |
| Application and nginx/Dagu/Omada file logs; severity normalisation; duplicate avoidance | open | `nix-mm6.5` |
| Omada syslog parse failure | open | `nix-mm6.16` |
| Dagu step logs unreadable by Alloy | `nix-mm6.3.1` | `nix-mm6.3.1` |
| nginx access log unreadable by Alloy | covered by `nix-mm6.5`, with the permission fact recorded here | `nix-mm6.5` |
| Alloy self-logs and pipeline failure detection | open | `nix-mm6.12` |
| `maxBackfillAge=1h` silent loss on outages | open (decision, not a bug) | `nix-mm6.12` |

## Re-run commands

All read-only except the marker block, which writes four harmless lines. Set
`FALCON=admin@10.0.0.50` and `VL=http://127.0.0.1:9428`.

```bash
# Runtime config of the collector
ssh $FALCON 'systemctl cat alloy | grep -E "ExecStart|Supplementary|DynamicUser"'
# Container log driver per container (expect journald)
F='{{.HostConfig.LogConfig.Type}}'
ssh $FALCON "for c in \$(sudo -n podman ps -a --format '{{.Names}}'); do
  echo \$c \$(sudo -n podman inspect \$c --format '$F'); done"
# What the journal holds per unit and container, last hour
ssh $FALCON 'journalctl --since -1h -o verbose --no-pager -q \
  | grep -E "^\s+(_SYSTEMD_UNIT|CONTAINER_NAME)=" | sort | uniq -c | sort -rn'
# What VictoriaLogs holds per collector label, 7 days (job:* skips OTLP)
Q='job:* | stats by (job,unit) count() c, min(_time) first, max(_time) last'
ssh $FALCON "curl -s $VL/select/logsql/query -d 'query=$Q' -d start=7d"
# Per-source absence checks
ssh $FALCON "for q in 'CONTAINER_NAME:*' 'unit:podman-omada.service' \
  'unit:nginx.service' 'unit:dolt-beads.service' 'unit:alloy.service'; do
  printf '%s -> ' \"\$q\"
  curl -s $VL/select/logsql/query -d \"query=\$q | stats count() c\" \
    -d start=7d; echo; done"
# Alloy syslog and journal counters
ssh $FALCON 'curl -s http://127.0.0.1:12346/metrics \
  | grep -E "^loki_source_(syslog_(entries|parsing_errors)|journal_target_lines)_total"'
# Permission check as the alloy user
ssh $FALCON 'U="#$(id -u alloy)"; for p in /var/log/nginx/access.log \
  /data/home-assistant/config/home-assistant.log /data/omada/logs/server.log \
  /data/omada/logs/mongod.log /var/lib/dagu/logs; do
  printf "%s: " $p
  sudo -n -u "$U" test -r $p && echo readable || echo NOT-readable; done'
# Marker test (harmless, writes 4 lines). Journal, then each syslog listener
M=nixmm63-audit-$(date +%s)
ssh $FALCON "logger -t nixmm63-audit $M-journal
  logger -n 127.0.0.1 -P 10516 -d --rfc3164 -t nixmm63-audit $M-syslog3164-udp
  logger -n 127.0.0.1 -P 10514 -d --rfc5424 -t nixmm63-audit $M-syslog5424-udp
  logger -n 127.0.0.1 -P 10514 -T --rfc5424 -t nixmm63-audit \
    $M-syslog5424-tcp
  sleep 20
  curl -s $VL/select/logsql/query -d 'query=$M | fields _time,job,_msg' -d start=10m"
```

## Limits of this audit

- A point-in-time snapshot on one day. Sample counts are not rates over time.
- The marker test covers the general journal path (negative result) and the
  syslog listeners (positive result). It does **not** cover a container's real
  stdout path end to end, since no collector exists to test. After nix-mm6.4
  lands, repeat it with a per-container marker. A container marker needs
  `podman exec <c> logger` or equivalent and needs owner approval for each
  production container.
- Whether Frigate ffmpeg or camera errors reach stdout is unverified (A-11).
- Whether any Omada device is configured to send syslog to Falcon is
  unverified (device-side). The 21 parse errors prove something sends to 10516.
- Alloy `max_age`, `use_incoming_timestamp` and `relabel`/`labels` behaviour was
  taken from observation and documented defaults. It was not re-read from source
  for the pinned `1.22.1`.
