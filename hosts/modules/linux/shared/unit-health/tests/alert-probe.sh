#!/usr/bin/env bash
# Collector -> the workstation's Alloy fragment -> VictoriaMetrics -> Falcon's
# Grafana rules and Discord routing -> a mock webhook. systemd, ss and passage
# are stubbed. Env: COLLECTOR, COLLECTOR_CONFIG, ALLOY_CONFIG, STUBS,
# GRAFANA_HOME, PROM_PLUGIN_DIR, PROV_{RULES,CONTACT,POLICY,TEMPLATES,MUTE},
# WEBHOOK_FILE, MOCK.
set -euo pipefail

work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; wait; rm -rf "$work"' EXIT
vm=127.0.0.1:18428
gf=127.0.0.1:13001
mkdir -p "$work"/{data,plugins,prov/datasources,prov/alerting,logs,discord,out,bin,connect} \
	"$work"/state/{stopped,unreadable} "$(dirname "$WEBHOOK_FILE")"
ln -s "$PROM_PLUGIN_DIR" "$work/plugins/prometheus"
for name in systemctl ss passage; do
	{
		echo "#!$(command -v python3)"
		cat "$STUBS"
	} >"$work/bin/$name"
	chmod +x "$work/bin/$name"
done

printf '{"status":101}' >"$work/connect/index.html"
python3 -m http.server 18765 --bind 127.0.0.1 --directory "$work/connect" >"$work/connect.log" 2>&1 &
python3 "$MOCK" "$work/discord" 19999 &
victoria-metrics -storageDataPath="$work/vm" -httpListenAddr="$vm" >"$work/vm.log" 2>&1 &

collect() {
	PATH="$work/bin:$PATH" STUB_STATE="$work/state" CONNECT_PORT=18765 \
		python3 -I "$COLLECTOR" "$COLLECTOR_CONFIG" "$work/out/unit-health.prom"
}
collect
(while sleep 2; do collect; done) >"$work/collect.log" 2>&1 &
collect_pid=$!
(while sleep 2; do
	printf 'smartctl_device_smart_status{host="v",service="smartd",device="nvme0"} 1\n' |
		curl -fsS --data-binary @- "http://$vm/api/v1/import/prometheus" || true
done) >"$work/other.log" 2>&1 &

cat "$ALLOY_CONFIG"/config.alloy "$ALLOY_CONFIG"/unit-health.alloy |
	sed -e "s@https://metrics.kube-stack.org/opentelemetry@http://$vm/opentelemetry@" \
		-e "s@/var/lib/alloy/queue@$work/queue@g" \
		-e "s@/run/unit-health@$work/out@" \
		-e 's/scrape_interval = "1m"/scrape_interval = "2s"\n  scrape_timeout = "1s"/' >"$work/probe.alloy"
alloy run --stability.level=public-preview --disable-reporting --storage.path="$work/alloy" \
	--server.http.listen-addr=127.0.0.1:12346 "$work/probe.alloy" >"$work/alloy.log" 2>&1 &

printf 'http://127.0.0.1:19999/api/webhooks/1/FAKE\n' >"$WEBHOOK_FILE"
printf '{"apiVersion":1,"datasources":[{"name":"Prometheus","uid":"prometheus","type":"prometheus","url":"http://%s"}]}\n' "$vm" >"$work/prov/datasources/metrics.yaml"
# Shrink only the timers; queries, thresholds and routing are the real ones.
jq '{apiVersion: 1, groups: (.groups | map(.interval = "10s" | .rules |= map(.for = "0s")))}' \
	"$PROV_RULES" >"$work/prov/alerting/rules.yaml"
jq '.policies[] |= (.group_wait="1s" | .group_interval="3s"
  | .routes |= map(.group_wait="1s" | .group_interval="3s"))' "$PROV_POLICY" >"$work/prov/alerting/policies.yaml"
cp "$PROV_CONTACT" "$work/prov/alerting/contactpoints.yaml"
cp "$PROV_TEMPLATES" "$work/prov/alerting/templates.yaml"
cp "$PROV_MUTE" "$work/prov/alerting/mute.yaml"

GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
	GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13001 GF_SECURITY_SECRET_KEY='' \
	GF_PLUGINS_PREINSTALL_DISABLED=true GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
	GF_SECURITY_ADMIN_PASSWORD=admin \
	grafana server --homepath "$GRAFANA_HOME" >"$work/grafana.log" 2>&1 &

die() {
	echo "FAIL $1"
	curl -fsS -u admin:admin "http://$gf/api/prometheus/grafana/api/v1/rules" | jq . >&2 || true
	tail -n 20 "$work"/*.log >&2
	exit 1
}
healthy() {
	curl -fsS -u admin:admin "http://$gf/api/prometheus/grafana/api/v1/rules" 2>/dev/null |
		jq -e '[.data.groups[].rules[]] | length > 0 and all(.[]; .health == "ok" and .lastEvaluation > "2000")' >/dev/null
}
ingested() {
	curl -fsSG --data-urlencode 'query=unit_health_active{host="v",unit="spotifyd.service"}' "http://$vm/api/v1/query" 2>/dev/null |
		jq -e '.data.result | length == 1' >/dev/null
}
sent() { cat "$work"/discord/[0-9]*.json 2>/dev/null | jq -r '..|strings' || true; }
expect() { # label, fixed string
	for _ in $(seq 1 60); do
		if grep -qF -- "$2" <<<"$(sent)"; then
			echo "PASS $1"
			return
		fi
		sleep 2
	done
	sent >&2
	die "$1"
}

for _ in $(seq 1 90); do
	ingested && healthy && break
	sleep 2
done
ingested || die ingestion
sleep 30
healthy || die rule-health
[ -z "$(sent)" ] || {
	sent >&2
	die healthy-host-is-quiet
}
echo "PASS healthy-host-is-quiet"

touch "$work/state/stopped/spotifyd.service"
expect stopped-critical-unit-alerts 'Critical user unit spotifyd.service on v is not active.'
echo broken.service >"$work/state/failed"
expect failed-unit-alerts 'The user unit broken.service on v is in the failed state.'
touch "$work/state/unreadable/hosts_v_backups_repwise_restic"
expect unreadable-secret-alerts 'The secrets check of backups fails on v.'
echo 4 >"$work/state/restarts"
expect flapping-unit-alerts 'systemd restarted the user unit flappy.service on v'
rm "$work/state/stopped/spotifyd.service"
expect recovery-resolves '**RESOLVED** unit-health: critical unit not active'
kill "$collect_pid" 2>/dev/null || true
rm -f "$work/out/unit-health.prom"
expect collector-missing-alerts 'v is shipping other metrics but no unit health: the collector or its Alloy scrape is missing or broken.'
