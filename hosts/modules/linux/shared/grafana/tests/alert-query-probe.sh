#!/usr/bin/env bash
# Proves Grafana-managed alert evaluation of VictoriaLogs numeric queries.
# Requires on PATH: grafana, victoria-logs, curl, jq. Env: GRAFANA_HOME (grafana
# package homepath), VL_PLUGIN_DIR (victoriametrics-logs-datasource plugin dir).
set -euo pipefail

work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; wait; chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT
vl=127.0.0.1:19428
gf=127.0.0.1:13000
auth=(-u admin:admin)

mkdir -p "$work"/{vl,data,plugins,prov/datasources,prov/alerting,logs}
ln -s "$VL_PLUGIN_DIR" "$work/plugins/victoriametrics-logs-datasource"

victoria-logs -storageDataPath="$work/vl" -httpListenAddr="$vl" >"$work/vl.log" 2>&1 &
cat >"$work/prov/datasources/vl.yaml" <<EOF
apiVersion: 1
datasources:
  - name: VictoriaLogs
    uid: victorialogs
    type: victoriametrics-logs-datasource
    access: proxy
    url: http://$vl
EOF

# mkrule <uid> <title> <logsql> <noDataState> <execErrState>
mkrule() {
	cat <<EOF
      - uid: $1
        title: $2
        condition: C
        for: 0s
        noDataState: $4
        execErrState: $5
        data:
          - refId: A
            relativeTimeRange: {from: 900, to: 0}
            datasourceUid: victorialogs
            model: {refId: A, expr: '$3', queryType: stats, editorMode: code, intervalMs: 1000, maxDataPoints: 43200}
          - refId: B
            datasourceUid: __expr__
            model: {refId: B, type: reduce, expression: A, reducer: last, settings: {mode: dropNN}}
          - refId: C
            datasourceUid: __expr__
            model: {refId: C, type: threshold, expression: B, conditions: [{evaluator: {type: gt, params: [2]}}]}
EOF
}
{
	printf 'apiVersion: 1\ngroups:\n  - orgId: 1\n    name: probe\n    folder: probe\n    interval: 10s\n    rules:\n'
	mkrule count-by-service count-by-service 'severity:error | stats by (service) count() as errors' NoData Error
	mkrule empty-result empty-result 'severity:fatal | stats by (service) count() as errors' NoData Error
	mkrule broken-query broken-query 'severity:error | stats by (' NoData Error
} >"$work/prov/alerting/rules.yaml"

cat >"$work/prov/alerting/contactpoints.yaml" <<EOF
apiVersion: 1
contactPoints:
  - orgId: 1
    name: probe-discord
    receivers:
      - uid: probe-discord
        type: discord
        settings:
          url: http://127.0.0.1:9/placeholder
          use_discord_username: false
EOF

GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" \
	GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
	GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13000 \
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
{
	for i in 1 2 3; do echo "{\"_msg\":\"boom $i\",\"_time\":\"$now\",\"host\":\"falcon\",\"service\":\"alpha\",\"severity\":\"error\"}"; done
	echo "{\"_msg\":\"bad\",\"_time\":\"$now\",\"host\":\"falcon\",\"service\":\"beta\",\"severity\":\"error\"}"
	echo "{\"_msg\":\"fine\",\"_time\":\"$now\",\"host\":\"falcon\",\"service\":\"gamma\",\"severity\":\"info\"}"
} | curl -fsS -X POST "http://$vl/insert/jsonline?_stream_fields=host,service&_msg_field=_msg&_time_field=_time" --data-binary @-
curl -fsS -X POST "http://$vl/internal/force_flush" >/dev/null || true
sleep 2

# query <logsql> -> prints the raw /api/ds/query response (instant stats query)
query() {
	jq -n --arg q "$1" '{queries:[{refId:"A",datasource:{uid:"victorialogs",type:"victoriametrics-logs-datasource"},expr:$q,queryType:"stats",editorMode:"code",intervalMs:1000,maxDataPoints:100}],from:"now-15m",to:"now"}' |
		curl -sS "${auth[@]}" -H 'Content-Type: application/json' -X POST "http://$gf/api/ds/query" -d @-
}

fail=0
check_jq() { # name, jq filter, JSON document
	if jq -e "$2" <<<"$3" >/dev/null; then echo "PASS $1"; else
		echo "FAIL $1"
		fail=1
	fi
}

echo "--- dimensioned count (multi-service)"
r=$(query 'severity:error | stats by (host, service) count() as errors')
echo "$r" | jq -c '.results.A | {status, frames: [.frames[]? | {schema: .schema.fields | map(.name), values: .data.values}]}'
check_jq dimensioned-count '[.results.A.frames[]?.data.values | flatten[]] | contains([3])' "$r"

echo "--- empty result"
r=$(query 'severity:fatal | stats by (service) count() as errors')
echo "$r" | jq -c '.results.A | {status, error, frames: (.frames|length)}'
check_jq empty-result-no-error '.results.A.error == null' "$r"

echo "--- query failure"
r=$(query 'severity:error | stats by (')
echo "$r" | jq -c '.results.A | {status, error}'
check_jq query-failure-surfaces '.results.A.error != null or .results.A.status >= 400' "$r"

echo "--- Grafana-managed rule evaluation (provisioned, evaluated by the backend)"
state() { # title -> JSON list of {labels,state} instances
	curl -sS "${auth[@]}" "http://$gf/api/prometheus/grafana/api/v1/rules" |
		jq -c --arg t "$1" '[.data.groups[].rules[] | select(.name==$t) | {health, alerts: [.alerts[]? | {service: .labels.service, state}]}][0]'
}
# Rules evaluate every 10s; wait until the ingested data has been evaluated.
for _ in $(seq 1 40); do
	if [ "$(state broken-query | jq -r '.health // "none"')" = error ] &&
		[ "$(state count-by-service | jq -r '.alerts | length')" -gt 0 ]; then break; fi
	sleep 3
done
for t in count-by-service empty-result broken-query; do echo "$t: $(state "$t")"; done
check_jq multi-service-dimension-alerting '.health=="ok" and ([.alerts[]|select(.service=="alpha" and .state=="Alerting")]|length)==1 and ([.alerts[]|select(.service=="beta" and .state=="Normal")]|length)==1' "$(state count-by-service)"
check_jq empty-result-evaluates-without-error '.health=="nodata" or .health=="ok"' "$(state empty-result)"
check_jq query-failure-reports-error-health '.health=="error"' "$(state broken-query)"
echo "--- native Discord contact point"
check_jq discord-contact-point-provisioned '[.[] | select(.name=="probe-discord" and .type=="discord")] | length == 1' "$(curl -sS "${auth[@]}" "http://$gf/api/v1/provisioning/contact-points")"

exit "$fail"
