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

mkdir -p "$work"/{vl,data,plugins,prov/datasources,prov/alerting,logs}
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
      | map(select(.name == "audit-security") | .interval = "10s" | .rules |= map(.for = "0s"))
    )
  }
' "$PROV_RULES" >"$work/prov/alerting/rules.yaml"

GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" \
	GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
	GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13001 \
	GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
	GF_SECURITY_ADMIN_PASSWORD=admin \
	grafana server --homepath "$GRAFANA_HOME" >"$work/grafana.log" 2>&1 &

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
wait_for "http://$gf/api/health"

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
ingest() { # account_id
	curl -fsS -H "AccountID: $1" -H "ProjectID: 0" \
		-X POST "http://$vl/insert/jsonline?_stream_fields=host,source,audit_key&_msg_field=_msg&_time_field=_time" \
		--data-binary @-
}

# Tenant 1:0 (private audit tenant): positive triggers on host=alpha and
# negative controls on host=quiet. host=silent receives no records.
ingest 1 <<EOF
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=USER_AUTH msg=audit(1700000000.100:1): pid=100 uid=1000 auid=1000 msg='op=PAM:authentication grantors=? acct=\"alice\" exe=\"/run/wrappers/bin/sudo\" hostname=? addr=? terminal=/dev/pts/0 res=failed'"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=PATH msg=audit(1700000000.101:2): item=1 name=\"/home/alice/.ssh/authorized_keys\" inode=42 nametype=CREATE"}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=PATH msg=audit(1700000000.102:3): item=1 name=\"/etc/systemd/system/backdoor.service\" inode=43 nametype=CREATE"}
{"_time":"$now","host":"alpha","source":"audit","audit_key":"kernel_module","_msg":"type=SYSCALL msg=audit(1700000000.103:4): arch=c000003e syscall=313 success=yes exit=0 comm=\"modprobe\" key=\"kernel_module\""}
{"_time":"$now","host":"alpha","source":"audit","_msg":"type=CONFIG_CHANGE msg=audit(1700000000.104:5): auid=0 ses=1 op=remove_rule key=\"ssh\" res=1"}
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
	rules_json | jq -c --arg t "$1" '[.data.groups[].rules[] | select(.name == $t) | {health, alerts: [.alerts[]? | {host: .labels.host, service: .labels.service, severity: .labels.severity, state}]}][0]'
}

# Wait until all 8 rules have evaluated after ingestion (Grafana staggers rule
# ticks across the 10s interval).
for _ in $(seq 1 40); do
	ready=$(rules_json | jq -r '
		[.data.groups[] | select(.name == "audit-security") | .rules[]] as $rs
		| ($rs | length == 8)
		and ($rs | all(.health == "ok"))
		and ([ $rs[] | select(.alerts[]?.state == "Alerting") ] | length == 7)
	')
	if [ "$ready" = "true" ]; then break; fi
	sleep 2
done

fail=0
check_jq() { # name, jq filter, JSON document
	if jq -e "$2" <<<"$3" >/dev/null; then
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
	echo "$title -> $s"
	check_jq "$title fires on alpha only" \
		'.health == "ok"
		 and ([.alerts[] | select(.host == "alpha" and .service == "auditd" and .state == "Alerting")] | length) == 1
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

exit "$fail"
