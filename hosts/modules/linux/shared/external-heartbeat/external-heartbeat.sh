# shellcheck shell=bash
# Pings external dead-man-switch checks (Healthchecks.io). Failures never abort
# the unit: a missed ping is itself the signal the external service alerts on.
: "${EH_STATE_DIR:?}"
: "${EH_METRICS_URL:=}"
: "${HEARTBEAT_HOST_URL:=}"
: "${HEARTBEAT_GRAFANA_URL:=}"

ping() {
	curl -fsS -m 10 --retry 3 -o /dev/null "${1%/}${2:-}" ||
		echo "external-heartbeat: ping failed for check '$3'" >&2
}

if [ -n "$HEARTBEAT_HOST_URL" ]; then
	ping "$HEARTBEAT_HOST_URL" "" host
fi

# Grafana is healthy only if its rule scheduler is still evaluating: the
# evaluation counter must have changed since the previous run (a drop means
# Grafana restarted and its counter reset, which still proves it is running).
if [ -n "$HEARTBEAT_GRAFANA_URL" ] && [ -n "$EH_METRICS_URL" ]; then
	state="$EH_STATE_DIR/grafana-evaluations"
	current=""
	if metrics="$(curl -fsS -m 10 "$EH_METRICS_URL")"; then
		current="$(printf '%s\n' "$metrics" |
			awk '/^grafana_alerting_rule_evaluations_total(\{| )/ { s += $NF; found = 1 } END { if (found) printf "%d", s }')"
	fi
	previous="$(cat "$state" 2>/dev/null || true)"
	if [ -n "$current" ]; then
		printf '%s' "$current" >"$state"
		if [ -z "$previous" ] || [ "$current" -ne "$previous" ]; then
			ping "$HEARTBEAT_GRAFANA_URL" "" grafana
		else
			echo "external-heartbeat: Grafana evaluations stalled at $current" >&2
		fi
	else
		echo "external-heartbeat: Grafana metrics unavailable or empty" >&2
	fi
fi
