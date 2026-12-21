#!/usr/bin/env bash
set -euo pipefail

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SOCKET="$WORK/tailscaled.sock"
# Create a real Unix socket so [ -S "$SOCKET" ] succeeds.
python3 - "$SOCKET" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
PY

STUB="$WORK/tailscale-stub"
LOG="$WORK/calls.log"

BASH_BIN="$(command -v bash)"
{
	printf '#!%s\n' "$BASH_BIN"
	cat <<'EOF'
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG"
# Strip --socket=...
if [[ "${1:-}" == --socket=* ]]; then
  shift
fi
case "${1:-} ${2:-}" in
  "status --json")
    cat "$TEST_STATE_FILE"
    ;;
  "up "*)
    printf '{"BackendState":"Running"}\n' > "$TEST_STATE_FILE"
    ;;
  "serve reset")
    ;;
  "serve --bg")
    ;;
  "serve status")
    cat "$TEST_SERVE_STATUS_FILE"
    ;;
  *)
    ;;
esac
EOF
} >"$STUB"
chmod +x "$STUB"

STATE_FILE="$WORK/state.json"
SERVE_STATUS_FILE="$WORK/serve-status.json"

# Case 1: NeedsLogin without auth key exits 0 without calling up or serve.
printf '{"BackendState":"NeedsLogin"}\n' >"$STATE_FILE"
printf '{"AllowFunnel":{}}\n' >"$SERVE_STATUS_FILE"
: >"$LOG"

TEST_LOG="$LOG" \
	TEST_STATE_FILE="$STATE_FILE" \
	TEST_SERVE_STATUS_FILE="$SERVE_STATUS_FILE" \
	ATUIN_TAILSCALE_BIN="$STUB" \
	ATUIN_TAILSCALE_SOCKET="$SOCKET" \
	ATUIN_TAILSCALE_HOSTNAME="atuin" \
	ATUIN_TAILSCALE_TAG="tag:atuin-server" \
	ATUIN_BACKEND_URL="http://127.0.0.1:8888" \
	ATUIN_TAILSCALE_AUTH_KEY_FILE="$WORK/missing-key" \
	ATUIN_TAILSCALE_WAIT_ATTEMPTS="2" \
	ATUIN_TAILSCALE_WAIT_INTERVAL_SEC="0" \
	"$ATUIN_TAILSCALE_SERVE_BIN"

if grep -q ' up ' "$LOG"; then
	echo "Unexpected 'tailscale up' when no auth key is present" >&2
	exit 1
fi
if grep -q ' serve ' "$LOG"; then
	echo "Unexpected 'tailscale serve' when unauthenticated" >&2
	exit 1
fi

# Case 2: NeedsLogin with auth key runs tailscale up with exclusive tag:atuin-server
# and configures tailnet-only HTTPS 443 Serve.
printf 'tskey-auth-fake-test\n' >"$WORK/auth-key"
printf '{"BackendState":"NeedsLogin"}\n' >"$STATE_FILE"
printf '{"AllowFunnel":{}}\n' >"$SERVE_STATUS_FILE"
: >"$LOG"

TEST_LOG="$LOG" \
	TEST_STATE_FILE="$STATE_FILE" \
	TEST_SERVE_STATUS_FILE="$SERVE_STATUS_FILE" \
	ATUIN_TAILSCALE_BIN="$STUB" \
	ATUIN_TAILSCALE_SOCKET="$SOCKET" \
	ATUIN_TAILSCALE_HOSTNAME="atuin" \
	ATUIN_TAILSCALE_TAG="tag:atuin-server" \
	ATUIN_BACKEND_URL="http://127.0.0.1:8888" \
	ATUIN_TAILSCALE_AUTH_KEY_FILE="$WORK/auth-key" \
	ATUIN_TAILSCALE_WAIT_ATTEMPTS="2" \
	ATUIN_TAILSCALE_WAIT_INTERVAL_SEC="0" \
	"$ATUIN_TAILSCALE_SERVE_BIN"

grep -q -- '--hostname=atuin --advertise-tags=tag:atuin-server --auth-key=file:' "$LOG"
grep -q -- '--accept-dns=false --accept-routes=false --ssh=false' "$LOG"
grep -q -- 'serve reset' "$LOG"
grep -q -- 'serve --bg --https=443 http://127.0.0.1:8888' "$LOG"
if grep -q -- 'funnel' "$LOG"; then
	echo "Unexpected 'funnel' invocation in serve configuration" >&2
	exit 1
fi

# Case 3: Refuses and resets if Funnel is ever reported enabled.
printf '{"BackendState":"Running"}\n' >"$STATE_FILE"
printf '{"AllowFunnel":{"atuin.example.ts.net:443":true}}\n' >"$SERVE_STATUS_FILE"
: >"$LOG"

if TEST_LOG="$LOG" \
	TEST_STATE_FILE="$STATE_FILE" \
	TEST_SERVE_STATUS_FILE="$SERVE_STATUS_FILE" \
	ATUIN_TAILSCALE_BIN="$STUB" \
	ATUIN_TAILSCALE_SOCKET="$SOCKET" \
	ATUIN_TAILSCALE_HOSTNAME="atuin" \
	ATUIN_TAILSCALE_TAG="tag:atuin-server" \
	ATUIN_BACKEND_URL="http://127.0.0.1:8888" \
	ATUIN_TAILSCALE_AUTH_KEY_FILE="" \
	ATUIN_TAILSCALE_WAIT_ATTEMPTS="2" \
	ATUIN_TAILSCALE_WAIT_INTERVAL_SEC="0" \
	"$ATUIN_TAILSCALE_SERVE_BIN" 2>/dev/null; then
	echo "Expected atuin-tailscale-serve to fail when Funnel is enabled" >&2
	exit 1
fi

echo "Atuin Tailscale Serve unit tests passed."
