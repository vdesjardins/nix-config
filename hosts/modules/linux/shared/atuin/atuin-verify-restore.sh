#!/usr/bin/env bash
set -euo pipefail

RESTORED_DB="${1:-${ATUIN_RESTORED_DB:-}}"

if [ -z "$RESTORED_DB" ] || [ ! -f "$RESTORED_DB" ]; then
	echo "Restored Atuin SQLite database not found: ${RESTORED_DB:-<unset>}" >&2
	exit 1
fi

INTEGRITY="$(sqlite3 "$RESTORED_DB" "PRAGMA integrity_check;")"
if [ "$INTEGRITY" != "ok" ]; then
	echo "Restored SQLite integrity_check failed: $INTEGRITY" >&2
	exit 1
fi

FK_CHECK="$(sqlite3 "$RESTORED_DB" "PRAGMA foreign_key_check;")"
if [ -n "$FK_CHECK" ]; then
	echo "Restored SQLite foreign_key_check failed: $FK_CHECK" >&2
	exit 1
fi

TABLES="$(sqlite3 "$RESTORED_DB" "SELECT name FROM sqlite_master WHERE type='table';")"
for required_table in users sessions store history; do
	if ! printf '%s\n' "$TABLES" | grep -qx "$required_table"; then
		echo "Restored Atuin database is missing required table: $required_table" >&2
		exit 1
	fi
done

USERS_COUNT="$(sqlite3 "$RESTORED_DB" "SELECT COUNT(*) FROM users;")"
STORE_COUNT="$(sqlite3 "$RESTORED_DB" "SELECT COUNT(*) FROM store;")"
HISTORY_COUNT="$(sqlite3 "$RESTORED_DB" "SELECT COUNT(*) FROM history;")"
SIZE_BYTES="$(stat -c '%s' "$RESTORED_DB")"

# Run an isolated atuin-server against a scratch copy so verification never
# mutates the restored artifact or collides with the live service.
SCRATCH_DIR="$(mktemp -d)"
SERVER_PID=""
cleanup() {
	if [ -n "$SERVER_PID" ]; then
		kill "$SERVER_PID" 2>/dev/null || true
		wait "$SERVER_PID" 2>/dev/null || true
	fi
	rm -rf "$SCRATCH_DIR"
}
trap cleanup EXIT

cp "$RESTORED_DB" "${SCRATCH_DIR}/atuin-server.db"
mkdir -p "${SCRATCH_DIR}/cfg"

PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"

ATUIN_HOST="127.0.0.1" \
	ATUIN_PORT="$PORT" \
	ATUIN_OPEN_REGISTRATION="false" \
	ATUIN_CONFIG_DIR="${SCRATCH_DIR}/cfg" \
	ATUIN_DB_URI="sqlite://${SCRATCH_DIR}/atuin-server.db" \
	ATUIN_METRICS__ENABLE="false" \
	atuin-server start >"${SCRATCH_DIR}/server.log" 2>&1 &
SERVER_PID="$!"

READY=0
for _ in $(seq 1 50); do
	if curl -fsS "http://127.0.0.1:${PORT}/healthz" >/dev/null 2>&1; then
		READY=1
		break
	fi
	if ! kill -0 "$SERVER_PID" 2>/dev/null; then
		echo "Isolated atuin-server exited prematurely during restore verification:" >&2
		cat "${SCRATCH_DIR}/server.log" >&2 || true
		exit 1
	fi
	sleep 0.2
done

if [ "$READY" -ne 1 ]; then
	echo "Isolated atuin-server did not become healthy on 127.0.0.1:${PORT}" >&2
	cat "${SCRATCH_DIR}/server.log" >&2 || true
	exit 1
fi

ROOT_JSON="$(curl -fsS "http://127.0.0.1:${PORT}/")"
if ! printf '%s' "$ROOT_JSON" | jq -e '.version | type == "string" and length > 0' >/dev/null; then
	echo "Unexpected / response from isolated atuin-server: $ROOT_JSON" >&2
	exit 1
fi

echo "Verified restored Atuin SQLite DB: ${RESTORED_DB} (bytes=${SIZE_BYTES}, users=${USERS_COUNT}, store=${STORE_COUNT}, history=${HISTORY_COUNT}, healthz=ok)"
