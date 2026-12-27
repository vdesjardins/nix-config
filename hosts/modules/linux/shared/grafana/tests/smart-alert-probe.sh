#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; wait; rm -rf "$work"' EXIT
vm=127.0.0.1:18428
gf=127.0.0.1:13001
mkdir -p "$work"/{data,plugins,prov/datasources,prov/alerting,logs}
ln -s "$PROM_PLUGIN_DIR" "$work/plugins/prometheus"

victoria-metrics -storageDataPath="$work/vm" -httpListenAddr="$vm" >"$work/vm.log" 2>&1 &
printf '{"apiVersion":1,"datasources":[{"name":"Prometheus","uid":"prometheus","type":"prometheus","url":"http://%s"}]}\n' "$vm" >"$work/prov/datasources/metrics.yaml"
jq '{apiVersion: 1, groups: (.groups | map(.interval = "10s" | .rules |= map(.for = "0s")))}' \
	"$PROV_RULES" >"$work/prov/alerting/rules.yaml"

GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
	GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13001 \
	GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
	GF_SECURITY_ADMIN_PASSWORD=admin \
	grafana server --homepath "$GRAFANA_HOME" >"$work/grafana.log" 2>&1 &

wait_for() {
	for _ in $(seq 1 60); do
		curl -fsS "$1" >/dev/null 2>&1 && return 0
		sleep 1
	done
	tail -n 30 "$work/"*.log >&2
	return 1
}
wait_for "http://$vm/health"
wait_for "http://$gf/api/health"

sample() {
	local metric=$1 host=$2 value=$3 timestamp=$4
	printf 'smartctl_device_%s{service="smartd",host="%s",device="nvme0"} %s %s\n' "$metric" "$host" "$value" "$timestamp"
}
now=$(date +%s%3N)
{
	for host in v falcon; do
		sample smart_status "$host" 1 "$((now - 120000))"
		sample media_errors "$host" 3 "$((now - 120000))"
		sample media_errors "$host" 3 "$((now - 60000))"
		sample available_spare_threshold "$host" 10 "$now"
	done
	sample smart_status v 0 "$now"
	sample critical_warning v 4 "$now"
	sample media_errors v 4 "$now"
	sample available_spare v 9 "$now"
	sample percentage_used v 90 "$now"
	sample smart_status falcon 1 "$now"
	sample critical_warning falcon 0 "$now"
	sample media_errors falcon 3 "$now"
	sample available_spare falcon 10 "$now"
	sample percentage_used falcon 89 "$now"
	printf 'smartctl_device_temperature{service="smartd",host="%s",device="nvme0",temperature_type="current"} %s %s\n' v 60 "$now" falcon 59 "$now"
} | curl -fsS --data-binary @- "http://$vm/api/v1/import/prometheus"
curl -fsS -X POST "http://$vm/internal/force_flush" >/dev/null

for _ in $(seq 1 40); do
	rules=$(curl -fsS -u admin:admin "http://$gf/api/prometheus/grafana/api/v1/rules")
	if jq -e '
		[.data.groups[] | select(.name == "smartd") | .rules[]] |
		length == 6 and all(.[]; .health == "ok" and
			([.alerts[]? | select(.state == "Alerting") | .labels | {host, device, service}]
			 == [{host:"v", device:"nvme0", service:"smartd"}]) and
			all(.alerts[]? | select(.state == "Alerting"); .annotations.summary | startswith("v / nvme0:")))
	' <<<"$rules" >/dev/null; then
		echo "All six SMART rules fire only for the unhealthy device"
		exit 0
	fi
	sleep 2
done
jq . <<<"$rules" >&2
tail -n 30 "$work/grafana.log" >&2
exit 1
