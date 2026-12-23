#!/usr/bin/env bash
# Runs real Grafana with the generated Discord provisioning against a local
# mock Discord receiver. Env: GRAFANA_HOME, PROV_CONTACT, PROV_POLICY,
# PROV_TEMPLATES, PROV_MUTE (generated provisioning files), WEBHOOK_FILE (path
# the contact point reads), MOCK (discord-mock.py). Requires grafana, python3,
# curl, jq on PATH. Tokens below are fake.
set -euo pipefail

work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$work"' EXIT
gf=127.0.0.1:13001
mock=127.0.0.1:19999
token=FAKETOKEN-0123456789
auth=(-u admin:admin)
fail=0
t() { # name, command...: PASS when the command succeeds
	local name=$1
	shift
	if "$@"; then echo "PASS $name"; else
		echo "FAIL $name"
		fail=1
	fi
}
# shellcheck disable=SC2329
eq() { [ "$1" -eq "$2" ]; }
# shellcheck disable=SC2329
has() { grep -qF -- "$1" <<<"$2"; }
# shellcheck disable=SC2329
lacks() { ! grep -qF -- "$1" <<<"$2"; }

mkdir -p "$work"/{data,plugins,prov/alerting,logs,discord} "$(dirname "$WEBHOOK_FILE")"

# Shrink only the timers so the probe runs in seconds; routing is the real one.
jq '.policies[] |= (.group_wait="1s" | .group_interval="3s" | .repeat_interval="600s"
  | .routes |= map(.group_wait="1s" | .group_interval="3s" | .repeat_interval="600s"))
  | (.policies[0].routes[] | select(.object_matchers[0][2]=="warning")).repeat_interval="12s"' \
	"$PROV_POLICY" >"$work/prov/alerting/policies.yaml"
cp "$PROV_CONTACT" "$work/prov/alerting/contactpoints.yaml"
cp "$PROV_TEMPLATES" "$work/prov/alerting/templates.yaml"
cp "$PROV_MUTE" "$work/prov/alerting/mute.yaml"

# shellcheck disable=SC2153
python3 "$MOCK" "$work/discord" "${mock##*:}" &

start_grafana() { # logfile
	GF_PATHS_DATA="$work/data" GF_PATHS_PLUGINS="$work/plugins" \
		GF_PATHS_PROVISIONING="$work/prov" GF_PATHS_LOGS="$work/logs" \
		GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=13001 \
		GF_SERVER_ROOT_URL=https://grafana.example.test/ \
		GF_SECURITY_SECRET_KEY='' \
		GF_PLUGINS_PREINSTALL_DISABLED=true GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
		GF_SECURITY_ADMIN_PASSWORD=admin \
		grafana server --homepath "$GRAFANA_HOME" >"$1" 2>&1 &
	gf_pid=$!
	for _ in $(seq 1 120); do
		curl -fsS "http://$gf/api/health" >/dev/null 2>&1 && return 0
		kill -0 "$gf_pid" 2>/dev/null || {
			tail -25 "$1" >&2; return 1
		}
		sleep 1
	done
	tail -25 "$1" >&2
	return 1
}
stop_grafana() {
	kill "$gf_pid" 2>/dev/null || true
	wait "$gf_pid" 2>/dev/null || true
}

api() { # method path json
	curl -sS --fail-with-body "${auth[@]}" -H 'Content-Type: application/json' \
		-H 'X-Disable-Provenance: true' -X "$1" "http://$gf$2" ${3:+-d "$3"} >"$work/resp" ||
		{
			cat "$work/resp" >&2
			return 1
		}
}
# set_rule <folder> <title> <service> <severity> <value 1|0> <summary> <logs_query>
# Expression-only rule: value 1 fires, value 0 resolves. The group is named
# after folder+title so the same title can exist in two folders.
set_rule() {
	local uid="$1-$2"
	jq -n --arg f "$1" --arg t "$2" --arg s "$3" --arg v "$4" --arg e "$5" --arg sum "$6" --arg q "$7" --arg uid "$uid" \
		'{title:$uid, folderUid:$f, interval:10, rules:[{
		  uid:$uid, title:$t, condition:"B", for:"0s", noDataState:"OK", execErrState:"OK",
		  orgID:1, folderUID:$f, ruleGroup:$uid,
		  labels:{service:$s, severity:$v, host:"falcon"},
		  annotations:{summary:$sum, runbook_url:"https://runbooks.example.test/x",
		    logs_query:$q, __dashboardUid__:"falcon-x", __panelId__:"2"},
		  data:[
		    {refId:"A", datasourceUid:"__expr__", model:{refId:"A", type:"math", expression:$e}},
		    {refId:"B", datasourceUid:"__expr__", model:{refId:"B", type:"threshold", expression:"A",
		      conditions:[{evaluator:{type:"gt", params:[0]}}]}}]}]}' >"$work/rule.json"
	api PUT "/api/v1/provisioning/folder/$1/rule-groups/$uid" "$(cat "$work/rule.json")"
}
setup_fixtures() {
	api POST /api/folders '{"uid":"f1","title":"f1"}'
	api POST /api/folders '{"uid":"f2","title":"f2"}'
	api POST /api/dashboards/db '{"dashboard":{"uid":"falcon-x","title":"x","panels":[{"id":2,"type":"text","title":"p"}]},"overwrite":true}'
}
messages() { find "$work/discord" -name '*.json' | wc -l; }
all_text() { cat "$work"/discord/*.json 2>/dev/null | jq -r '..|strings' || true; }
wait_messages() { # n, timeout
	for _ in $(seq 1 "$2"); do
		[ "$(messages)" -ge "$1" ] && return 0
		sleep 1
	done
	return 1
}

echo "=== webhook present ==="
printf 'http://%s/api/webhooks/1/%s\n' "$mock" "$token" >"$WEBHOOK_FILE"
start_grafana "$work/grafana.log"
t grafana-starts-with-webhook true

cps=$(curl -sS "${auth[@]}" "http://$gf/api/v1/provisioning/contact-points")
t discord-contact-point-provisioned jq -e '[.[]|select(.name=="falcon-discord" and .type=="discord")]|length==1' <<<"$cps"
t contact-point-api-redacts-url lacks "$token" "$cps"

setup_fixtures
# Two same-named rules (two folders) with equal host/service/alertname form one
# group; another service forms its own group.
set_rule f1 HighErrors alpha critical 1 'alpha errors high @everyone <@123456> @here' 'service:alpha severity:error'
set_rule f2 HighErrors alpha critical 1 'alpha errors high' 'service:alpha severity:error'
set_rule f1 HighErrors-beta beta critical 1 'beta errors high' 'service:beta severity:error'
wait_messages 2 60 || true
sleep 15
t two-groups-notified-once-each eq "$(messages)" 2
echo "--- sample message"
head -c 2000 "$work"/discord/001.json
echo
text=$(all_text)
for want in 'service: alpha' 'host: falcon' 'severity: critical' 'evidence' 'Runbook' 'Dashboard' 'explore?schemaVersion' 'Silence' '[FIRING: 2]'; do
	t "message-contains-$want" has "$want" "$text"
done
for bad in '@everyone' '@here' '<@123456>'; do
	t "mention-neutralised-$bad" lacks "$bad" "$text"
done
t dashboard-link-uses-external-url has 'https://grafana.example.test/d/falcon-x' "$text"
t log-has-no-webhook-secret lacks "$token" "$(cat "$work/grafana.log")"

# Resolved
set_rule f1 HighErrors alpha critical 0 'alpha errors high' 'service:alpha severity:error'
set_rule f2 HighErrors alpha critical 0 'alpha errors high' 'service:alpha severity:error'
wait_messages 3 60 || true
sleep 15
resolved=$(grep -l 'RESOLVED' "$work"/discord/*.json | wc -l)
echo "resolved messages: $resolved"
t resolved-sent-per-alert-not-repeated bash -c "[ $resolved -ge 1 ] && [ $resolved -le 2 ]"
settled=$(messages)
sleep 15
t resolved-not-resent eq "$(messages)" "$settled"

# Repeat: warning repeats (12s in the probe), critical does not.
before=$(messages)
set_rule f1 DiskLow gamma warning 1 'gamma disk low' 'service:gamma severity:error'
wait_messages $((before + 1)) 60 || true
sleep 40
n=$(($(messages) - before))
echo "warning messages in ~25s: $n"
t warning-repeats-bounded bash -c "[ $n -ge 2 ] && [ $n -le 4 ]"

set_rule f1 DiskLow gamma warning 0 'gamma disk low' 'service:gamma severity:error'
sleep 25
# Silence suppresses; info is muted.
before=$(messages)
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
later=$(date -u -d '+10 min' +%Y-%m-%dT%H:%M:%SZ)
jq -n --arg a "$now" --arg b "$later" '{matchers:[{name:"service",value:"quiet",isRegex:false,isEqual:true}],startsAt:$a,endsAt:$b,createdBy:"probe",comment:"probe"}' |
	curl -fsS "${auth[@]}" -H 'Content-Type: application/json' -X POST "http://$gf/api/alertmanager/grafana/api/v2/silences" -d @- >/dev/null
set_rule f1 HighErrors-quiet quiet critical 1 'silenced' 'service:quiet severity:error'
set_rule f1 Noisy chatty info 1 'info only' 'service:chatty severity:error'
sleep 30
t silence-and-info-send-nothing eq "$(messages)" "$before"

stop_grafana
echo "=== webhook file missing ==="
rm -f "$WEBHOOK_FILE"
if start_grafana "$work/grafana-missing.log"; then
	echo "RESULT grafana started without the webhook file"
else
	echo "RESULT grafana refused to start without the webhook file"
	grep -iE 'error|fail' "$work/grafana-missing.log" | tail -3 | cut -c1-300
fi
stop_grafana

echo "=== placeholder webhook (what activation writes when passage has no entry) ==="
printf 'https://webhook-not-provisioned.invalid/\n' >"$WEBHOOK_FILE"
rm -rf "$work"/data/* "$work"/discord/*.json
start_grafana "$work/grafana-placeholder.log"
t grafana-starts-with-placeholder true
setup_fixtures
before=$(messages)
set_rule f1 HighErrors-delta delta critical 1 'delta errors' 'service:delta severity:error'
sleep 30
t placeholder-sends-nothing eq "$(messages)" "$before"
sleep 40
curl -sS "${auth[@]}" "http://$gf/api/alertmanager/grafana/config/api/v1/receivers" | head -c 1200 || true
echo
grep -iE "notify|dispatch|retry|discord" "$work/grafana-placeholder.log" | grep -v featuremgmt | head -8 | cut -c1-500 || true
t placeholder-failure-is-logged grep -qiE "webhook-not-provisioned|failed to send|notify" "$work/grafana-placeholder.log"
stop_grafana

exit "$fail"
