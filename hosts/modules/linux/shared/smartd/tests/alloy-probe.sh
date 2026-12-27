#!/usr/bin/env bash
set -euo pipefail
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT

mkdir fixture
cat >fixture/metrics <<'EOF'
# TYPE smartctl_device_smart_status gauge
smartctl_device_smart_status{device="nvme0"} 1
# TYPE smartctl_device_critical_warning gauge
smartctl_device_critical_warning{device="nvme0"} 4
# TYPE smartctl_device_media_errors counter
smartctl_device_media_errors{device="nvme0"} 3
# TYPE smartctl_device gauge
smartctl_device{device="nvme0",serial_number="synthetic"} 1
EOF
python3 -m http.server 9633 --bind 127.0.0.1 --directory fixture >fixture.log 2>&1 &
victoria-metrics -storageDataPath=vm -httpListenAddr=127.0.0.1:18428 >vm.log 2>&1 &
# Preserve the real scrape, filter and OTLP relay; redirect only the metrics
# backend and shorten the scrape interval for the fixture.
sed -e 's@https://metrics.kube-stack.org/opentelemetry@http://127.0.0.1:18428/opentelemetry@' \
	-e "s@/var/lib/alloy/queue@$PWD/queue@g" \
	-e 's/scrape_interval = "1m"/scrape_interval = "1s"\n  scrape_timeout = "1s"\n  scrape_protocols = ["PrometheusText0.0.4"]\n  scrape_fallback_protocol = "PrometheusText0.0.4"/' \
	"$ALLOY_CONFIG"/*.alloy >probe.alloy
alloy run --stability.level=public-preview --disable-reporting --storage.path=alloy-data \
	--server.http.listen-addr=127.0.0.1:12346 probe.alloy >alloy.log 2>&1 &

query() {
	curl -fsSG --data-urlencode "query=$1" http://127.0.0.1:18428/api/v1/query
}
for _ in $(seq 1 40); do
	if query 'smartctl_device_critical_warning{host="v",service="smartd",device="nvme0"}' 2>/dev/null |
		jq -e '.data.result[0].value[1] == "4"' >/dev/null; then
		query 'smartctl_device{serial_number="synthetic"}' | jq -e '.data.result == []'
		query '{__name__=~"smartctl_device_media_errors(_total)?",host="v",service="smartd",device="nvme0"}' | jq -e '.data.result[0].value[1] == "3"'
		exit 0
	fi
	sleep 1
done
tail -n 30 alloy.log vm.log >&2
exit 1
