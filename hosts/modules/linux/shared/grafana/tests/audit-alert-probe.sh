#!/usr/bin/env bash
# Proves Grafana-managed evaluation of the provisioned audit alert rules against
# VictoriaLogs tenant 1:0 (positive triggers, negative controls, tenant
# isolation, and per-host silent-host gap detection).
set -euo pipefail

work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT
vl=127.0.0.1:19438
gf=127.0.0.1:13001
auth=(-u admin:admin)

mkdir -p "$work"/{vl,data,plugins,prov/datasources,prov/alerting,logs,discord} /tmp/falcon-audit-probe
printf 'http://127.0.0.1:19999/api/webhooks/1/FAKE-OPS\n' >/tmp/falcon-audit-probe/ops
printf 'http://127.0.0.1:19999/api/webhooks/2/FAKE-AUDIT\n' >/tmp/falcon-audit-probe/events
python3 "$MOCK" "$work/discord" 19999 &
cp "$PROV_CONTACT" "$work/prov/alerting/contact.yaml"
cp "$PROV_TEMPLATES" "$work/prov/alerting/templates.yaml"
cp "$PROV_MUTE" "$work/prov/alerting/mute.yaml"
jq '(.policies[0].routes[] | select(.receiver == "falcon-discord")) |= (.group_wait = "1s" | .group_interval = "5s")
  | (.policies[0].routes[] | select(.receiver == "falcon-audit-discord")) |= (.group_wait = "2s")' \
	"$PROV_POLICY" >"$work/prov/alerting/policy.yaml"
ln -s "$VL_PLUGIN_DIR" "$work/plugins/victoriametrics-logs-datasource"

victoria-logs -storageDataPath="$work/vl" -httpListenAddr="$vl" >"$work/vl.log" 2>&1 &

jq --arg url "http://$vl" '
  {apiVersion: 1, datasources: (.datasources | map(select(.uid == "victorialogs-audit") | .url = $url))}
' "$PROV_DATASOURCES" >"$work/prov/datasources/audit.yaml"

jq '
  {
    apiVersion: 1,
    groups: (
      .groups
      | map(select(.name == "audit-security") | .interval = "10s" | .rules |= map(
          .for = "0s" | if .labels.audit_notification == "event"
          then .data[0].relativeTimeRange.from = 45 else . end
        ))
    )
  }
' "$PROV_RULES" >"$work/prov/alerting/rules.yaml"

wait_for() {
	for _ in $(seq 1 120); do
		curl -fsS "$1" >/dev/null 2>&1 && return 0
		sleep 1
	done
	echo "timeout waiting for $1" >&2
	tail -30 "$work/grafana.log" >&2 || true
	return 1
}
wait_for "http://$vl/health"
ingest() { # account_id
	curl -fsS -H "AccountID: $1" -H "ProjectID: 0" \
		-X POST "http://$vl/insert/jsonline?_stream_fields=host,source,audit_key&_msg_field=_msg&_time_field=_time" \
		--data-binary @-
}

# Seed alpha before evaluation so the only operational gap is on silent.
baseline=$(date -u +%Y-%m-%dT%H:%M:%SZ)
ingest 1 <<EOF
{"_time":"$baseline","host":"alpha","source":"audit","_msg":"type=DAEMON_ROTATE"}
EOF
curl -fsS -X POST "http://$vl/internal/force_flush" >/dev/null

GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" \
	GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
	GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13001 \
	GF_PLUGINS_PREINSTALL_DISABLED=true GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
	GF_UNIFIED_ALERTING_ALERTMANAGER_CONFIG_POLL_INTERVAL=2s GF_SECURITY_ADMIN_PASSWORD=admin \
	grafana server --homepath "$GRAFANA_HOME" >"$work/grafana.log" 2>&1 &
wait_for "http://$gf/api/health"

# Provisioning saves the policy before the embedded Alertmanager loads it.
receivers_ready() {
	curl -fsS "${auth[@]}" "http://$gf/api/alertmanager/grafana/config/api/v1/receivers" |
		jq -e 'any(.[]; .name == "falcon-audit-discord" and .active)' >/dev/null
}
for _ in $(seq 1 30); do
	if receivers_ready; then break; fi
	sleep 1
done
receivers_ready

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
# Tenant 1:0 (private audit tenant): positive triggers on host=alpha and
# negative controls on host=quiet. host=silent receives no records.
ingest 1 <<EOF
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=USER_AUTH msg=audit(1700000000.100:1): pid=100 uid=1000 auid=1000 msg='op=PAM:authentication grantors=? acct=\"alice\" exe=\"/run/wrappers/bin/sudo\" hostname=? addr=? terminal=/dev/pts/0 res=failed'"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=USER_ACCT msg=audit(1700000000.100:1): exe=\"/run/wrappers/bin/sudo\" res=failed"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=PATH msg=audit(1700000000.101:10): item=1 name=\"/home/alice/.ssh/authorized_keys\" inode=42 nametype=CREATE"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=SYSCALL msg=audit(1700000000.101:2): syscall=316 ppid=8 pid=321 auid=1001 euid=0 exe=\"/bin/fixture-writer\"\u001dSYSCALL=renameat2 AUID=fixture EUID=root"}
{"_time":"$now","host":"quiet","source":"audit","_msg":"type=SYSCALL msg=audit(1700000000.101:10): syscall=316 ppid=8 pid=987 auid=1002 euid=0 exe=\"/bin/wrong-host\""}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=USER_CMD msg=audit(1700000000.101:10): msg='type=SYSCALL pid=987 auid=1002 euid=0 exe=\"/bin/wrong-record\"'"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=PATH msg=audit(1700000000.101:2): item=1 name=\"/home/alice/.ssh/authorized_keys\" inode=42 nametype=CREATE"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=PATH msg=audit(1700000000.102:3): item=1 name=\"/etc/systemd/system/backdoor.service\" inode=43 nametype=CREATE"}
{"_time":"$now","host":"alpha","source":"audit","audit_key":"kernel_module","_msg":"type=SYSCALL msg=audit(1700000000.103:4): arch=c000003e syscall=313 success=yes exit=0 comm=\"modprobe\" key=\"kernel_module\""}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:5): auid=0 ses=1 op=remove_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:51): auid=0 ses=1 op=add_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:52): auid=0 ses=1 op=add_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:53): auid=0 ses=1 op=add_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:54): auid=0 ses=1 op=add_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:55): auid=0 ses=1 op=add_rule key=\"ssh\" res=1"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=DAEMON_ERR msg=audit(1700000000.105:6): op=format-raw msg=NULL res=failed"}
{"_time":"$now","host":"quiet","source":"audit","_msg":"type=PATH msg=audit(1700000000.106:7): item=1 name=\"/home/alice/.ssh/known_hosts\" inode=44 nametype=NORMAL"}
{"_time":"$now","host":"quiet","source":"audit","_msg":"type=DAEMON_ROTATE msg=audit(1700000000.107:8): op=rotate-logs auid=0 pid=1 res=success"}
EOF

# Tenant 0:0 (public tenant): must remain invisible to VictoriaLogs Audit (1:0).
ingest 0 <<EOF
{"_time":"$now","host":"public-leak","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.108:9): auid=0 ses=1 op=remove_rule res=1"}
EOF

curl -fsS -X POST "http://$vl/internal/force_flush" >/dev/null || true

rules_json() {
	curl -sS "${auth[@]}" "http://$gf/api/prometheus/grafana/api/v1/rules"
}

rule_state() { # title
	rules_json | jq -c --arg t "$1" '[.data.groups[].rules[] | select(.name == $t) | {health, lastError, alerts: [.alerts[]? | {host: .labels.host, service: .labels.service, severity: .labels.severity, state}]}][0]'
}

# Wait until all 8 rules have evaluated after ingestion (Grafana staggers rule
# ticks across the 10s interval).
for _ in $(seq 1 40); do
	ready=$(rules_json | jq -r '
		[.data.groups[] | select(.name == "audit-security") | .rules[]] as $rs
		| ($rs | length == 8)
		and ($rs | all(.health == "ok"))
		and ([ $rs[].alerts[]? | select(.state == "Alerting") ] | length == 13)
	')
	if [ "$ready" = "true" ]; then break; fi
	sleep 2
done

fail=0
check_jq() { # name, jq filter, JSON document, optional jq flags
	if jq -e "${@:4}" "$2" <<<"$3" >/dev/null; then
		echo "PASS $1"
	else
		echo "FAIL $1: $3"
		fail=1
	fi
}

for title in \
	"auditd: sudo/su failure" \
	"auditd: ssh authorized_keys or sshd config changed" \
	"auditd: new systemd unit or timer" \
	"auditd: kernel module loaded or unloaded" \
	"auditd: config changed or daemon stopped" \
	"auditd: backlog or daemon lost events"; do
	s=$(rule_state "$title")
	expected=1
	if [[ $title == "auditd: ssh authorized_keys or sshd config changed" ]]; then expected=2; fi
	if [[ $title == "auditd: config changed or daemon stopped" ]]; then expected=6; fi
	echo "$title -> $s"
	check_jq "$title fires on alpha only" \
		'.health == "ok"
		 and ([.alerts[] | select(.host == "alpha" and .service == "auditd" and .state == "Alerting")] | length) == '"$expected"'
		 and ([.alerts[] | select(.host == "quiet" and .state == "Alerting")] | length) == 0
		 and ([.alerts[] | select(.host == "public-leak")] | length) == 0' \
		"$s"
done

s_alpha=$(rule_state "auditd: silent host (alpha)")
echo "auditd: silent host (alpha) -> $s_alpha"
check_jq "silent-host-alpha is normal" \
	'.health == "ok" and ([.alerts[]? | select(.state == "Alerting")] | length) == 0' \
	"$s_alpha"

s_silent=$(rule_state "auditd: silent host (silent)")
echo "auditd: silent host (silent) -> $s_silent"
check_jq "silent-host-silent fires" \
	'.health == "ok" and ([.alerts[]? | select(.host == "silent" and .service == "auditd" and .severity == "warning" and .state == "Alerting")] | length) == 1' \
	"$s_silent"

if [[ $fail != 0 ]]; then exit "$fail"; fi

# Wait for initial deliveries before recovering the operational gap.
for _ in $(seq 1 20); do
	if [[ -f "$work/discord/paths" ]] && [[ $(wc -l <"$work/discord/paths") -ge 7 ]]; then break; fi
	sleep 1
done

recovered=$(date -u +%Y-%m-%dT%H:%M:%SZ)
# A companion SYSCALL can arrive after its PATH notification was sent.
ingest 1 <<EOF
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=SYSCALL msg=audit(1700000000.101:10): syscall=316 pid=654 auid=4294967295 euid=0 exe=\"/bin/late-writer\""}
{"_time":"$recovered","host":"silent","source":"audit","_msg":"type=DAEMON_ROTATE msg=audit(1700000000.107:11): op=rotate-logs"}
EOF
curl -fsS -X POST "http://$vl/internal/force_flush" >/dev/null

# Prove enrichment arrived while the event was still in the window, not merely
# that a record arriving after expiry did not trigger another notification.
late_actor_ready() {
	rules_json | jq -e 'any(.data.groups[].rules[].alerts[]?;
		.labels.audit_id == "1700000000.101:10" and .labels.audit_exe == "/bin/late-writer" and .state == "Alerting")' >/dev/null
}
for _ in $(seq 1 15); do
	if late_actor_ready; then break; fi
	sleep 1
done
if ! late_actor_ready; then
	echo "FAIL late actor was not joined while its event was active" >&2
	fail=1
fi

# Wait past the event window and allow for Grafana's missing-series eviction.
sleep 70
check_jq "events cleared from Grafana" \
	'[.data.groups[] | select(.name == "audit-security") | .rules[].alerts[]? | select(.state == "Alerting")] | length == 0' \
	"$(rules_json)"
# event_time is a jq variable, not a shell expansion.
# shellcheck disable=SC2016
check_jq "grouped audit events use the security webhook with bounded burst size and never resolve; the gap fires and resolves on ops" '
	([.[] | select(.path == "/api/webhooks/2/FAKE-AUDIT")] | length) == 6
	and ([.[] | select(.path == "/api/webhooks/1/FAKE-OPS")] | length) == 2
	and ([.[] | select(.path == "/api/webhooks/2/FAKE-AUDIT") | .body.content | select(length <= 2000)] | length) == 6
	and ([.[] | select(.path == "/api/webhooks/2/FAKE-AUDIT") | .body | .. | strings | select(contains("[Audit event]"))] | length) == 6
	and ([.[] | select(.path == "/api/webhooks/2/FAKE-AUDIT") | .body.content | select(contains("Host: alpha") and contains("When: " + $event_time) and contains("Audit ID: 1700000000.101:2\n") and contains("Audit ID: 1700000000.101:10\n") and contains("Process: `/bin/fixture-writer` (PID 321)") and contains("Login UID: 1001 (`fixture`) | Effective UID: 0 (`root`)") and contains("Operation: renameat2") and contains("Process: unknown") and contains("Login UID: unknown | Effective UID: unknown"))] | length) == 1
	and ([.[] | select(.path == "/api/webhooks/2/FAKE-AUDIT") | .body.content | select(contains("... and 2 more event(s)"))] | length) == 1
	and ([.[] | .body.content | select(contains("wrong-host") or contains("wrong-record") or contains("late-writer"))] | length) == 0
	and ([.[] | select(.path == "/api/webhooks/1/FAKE-OPS") | .body | .. | strings | select(contains("silent host") and contains("RESOLVED"))] | length) >= 1
' "$(jq -s '.' "$work"/discord/*.json)" --arg event_time "$now"
if [[ $fail != 0 ]]; then
	grep -Ei 'notify|dispatcher|template|error' "$work/grafana.log" | tail -80 >&2 || true
fi
exit "$fail"
