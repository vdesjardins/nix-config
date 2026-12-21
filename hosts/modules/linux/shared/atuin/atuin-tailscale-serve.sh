#!/usr/bin/env bash
set -euo pipefail

SOCKET="${ATUIN_TAILSCALE_SOCKET:-/run/atuin-tailscale/tailscaled.sock}"
HOSTNAME="${ATUIN_TAILSCALE_HOSTNAME:-atuin}"
TAG="${ATUIN_TAILSCALE_TAG:-tag:atuin-server}"
BACKEND_URL="${ATUIN_BACKEND_URL:-http://127.0.0.1:8888}"
AUTH_KEY_FILE="${ATUIN_TAILSCALE_AUTH_KEY_FILE:-}"
TAILSCALE_BIN="${ATUIN_TAILSCALE_BIN:-tailscale}"
WAIT_ATTEMPTS="${ATUIN_TAILSCALE_WAIT_ATTEMPTS:-30}"
WAIT_INTERVAL_SEC="${ATUIN_TAILSCALE_WAIT_INTERVAL_SEC:-1}"

ts() {
	"$TAILSCALE_BIN" --socket="$SOCKET" "$@"
}

SOCKET_READY=0
for _ in $(seq 1 "$WAIT_ATTEMPTS"); do
	if [ -S "$SOCKET" ] && ts status --json >/dev/null 2>&1; then
		SOCKET_READY=1
		break
	fi
	sleep "$WAIT_INTERVAL_SEC"
done

if [ "$SOCKET_READY" -ne 1 ]; then
	echo "atuin-tailscale-serve: timed out waiting for socket $SOCKET" >&2
	exit 1
fi

BACKEND_STATE="$(ts status --json | jq -r '.BackendState // ""')"

if [ "$BACKEND_STATE" != "Running" ]; then
	if [ -n "$AUTH_KEY_FILE" ] && [ -s "$AUTH_KEY_FILE" ]; then
		ts up \
			--hostname="$HOSTNAME" \
			--advertise-tags="$TAG" \
			--auth-key="file:${AUTH_KEY_FILE}" \
			--accept-dns=false \
			--accept-routes=false \
			--ssh=false
		BACKEND_STATE="$(ts status --json | jq -r '.BackendState // ""')"
	else
		echo "atuin-tailscale-serve: dedicated node '${HOSTNAME}' is in state '${BACKEND_STATE:-unknown}' and no auth key file is present; authenticate manually or provision the passage auth key." >&2
		exit 0
	fi
fi

if [ "$BACKEND_STATE" != "Running" ]; then
	echo "atuin-tailscale-serve: expected BackendState=Running, got '${BACKEND_STATE}'" >&2
	exit 1
fi

# Reset any stale Serve or Funnel configuration before applying tailnet-only HTTPS Serve on 443.
ts serve reset
ts serve --bg --https=443 "$BACKEND_URL"

SERVE_JSON="$(ts serve status --json)"
if printf '%s' "$SERVE_JSON" | jq -e '(.AllowFunnel // {}) | to_entries | any(.value == true)' >/dev/null; then
	echo "atuin-tailscale-serve: refusing configuration with Funnel enabled!" >&2
	ts serve reset || true
	exit 1
fi

echo "atuin-tailscale-serve: tailnet-only HTTPS 443 -> ${BACKEND_URL} active on node '${HOSTNAME}' (${TAG})"
