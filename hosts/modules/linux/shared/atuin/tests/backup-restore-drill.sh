#!/usr/bin/env bash
set -euo pipefail

# Isolated end-to-end backup and restore drill using real atuin-server, atuin CLI,
# sqlite3 online backup, and a local scratch Restic repository.

WORK="$(mktemp -d)"
SRV1_PID=""
SRV2_PID=""

cleanup() {
	if [ -n "$SRV1_PID" ]; then
		kill "$SRV1_PID" 2>/dev/null || true
		wait "$SRV1_PID" 2>/dev/null || true
	fi
	if [ -n "$SRV2_PID" ]; then
		kill "$SRV2_PID" 2>/dev/null || true
		wait "$SRV2_PID" 2>/dev/null || true
	fi
	rm -rf "$WORK"
}
trap cleanup EXIT

free_port() {
	python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

wait_healthy() {
	local port="$1"
	local pid="$2"
	local log_file="$3"
	for _ in $(seq 1 50); do
		if curl -fsS "http://127.0.0.1:${port}/healthz" >/dev/null 2>&1; then
			return 0
		fi
		if ! kill -0 "$pid" 2>/dev/null; then
			echo "atuin-server exited early:" >&2
			cat "$log_file" >&2 || true
			return 1
		fi
		sleep 0.2
	done
	echo "atuin-server failed to become healthy on port $port" >&2
	cat "$log_file" >&2 || true
	return 1
}

write_client_config() {
	local cfg_dir="$1"
	local data_dir="$2"
	local port="$3"
	mkdir -p "$cfg_dir" "$data_dir"
	cat >"${cfg_dir}/config.toml" <<EOF
sync_address = "http://127.0.0.1:${port}"
auto_sync = false
update_check = false
db_path = "${data_dir}/history.db"
key_path = "${data_dir}/key"
session_path = "${data_dir}/session"
record_store_path = "${data_dir}/records.db"

[sync]
records = true
EOF
}

# 1. Boot primary scratch atuin-server with SQLite and open registration for bootstrap.
SRV1_DIR="${WORK}/srv1"
mkdir -p "${SRV1_DIR}/cfg"
SRV1_PORT="$(free_port)"
SRV1_DB="${SRV1_DIR}/atuin-server.db"

ATUIN_HOST="127.0.0.1" \
	ATUIN_PORT="$SRV1_PORT" \
	ATUIN_OPEN_REGISTRATION="true" \
	ATUIN_CONFIG_DIR="${SRV1_DIR}/cfg" \
	ATUIN_DB_URI="sqlite://${SRV1_DB}" \
	ATUIN_METRICS__ENABLE="false" \
	atuin-server start >"${SRV1_DIR}/server.log" 2>&1 &
SRV1_PID="$!"
wait_healthy "$SRV1_PORT" "$SRV1_PID" "${SRV1_DIR}/server.log"

# 2. Register a synthetic account, record a unique marker, and sync to server #1.
CLIENT1_CFG="${WORK}/client1/cfg"
CLIENT1_DATA="${WORK}/client1/data"
write_client_config "$CLIENT1_CFG" "$CLIENT1_DATA" "$SRV1_PORT"

TEST_USER="drilluser"
TEST_EMAIL="drill@example.test"
TEST_PASS="correct-horse-battery-staple-99"
MARKER="echo atuin-sqlite-restore-drill-marker-20261221"

HOME="${WORK}/client1" \
	ATUIN_CONFIG_DIR="$CLIENT1_CFG" \
	ATUIN_SESSION="drill-session-1" \
	atuin register -u "$TEST_USER" -e "$TEST_EMAIL" -p "$TEST_PASS" >/dev/null

ESCROWED_KEY="$(
	HOME="${WORK}/client1" \
		ATUIN_CONFIG_DIR="$CLIENT1_CFG" \
		atuin key
)"
if [ -z "$ESCROWED_KEY" ]; then
	echo "Failed to read escrowed Atuin encryption key" >&2
	exit 1
fi

HIST_ID="$(
	HOME="${WORK}/client1" \
		ATUIN_CONFIG_DIR="$CLIENT1_CFG" \
		ATUIN_SESSION="drill-session-1" \
		atuin history start -- "$MARKER"
)"
HOME="${WORK}/client1" \
	ATUIN_CONFIG_DIR="$CLIENT1_CFG" \
	ATUIN_SESSION="drill-session-1" \
	atuin history end --exit 0 -- "$HIST_ID" >/dev/null

HOME="${WORK}/client1" \
	ATUIN_CONFIG_DIR="$CLIENT1_CFG" \
	atuin sync -f >/dev/null

# 3. Take an online SQLite snapshot while server #1 is still running and writing WAL.
SNAPSHOT_DIR="${WORK}/snapshots"
ATUIN_DB_PATH="$SRV1_DB" \
	ATUIN_SNAPSHOT_DIR="$SNAPSHOT_DIR" \
	ATUIN_SNAPSHOT_NAME="atuin-server.db" \
	"$ATUIN_BACKUP_SNAPSHOT_BIN"

# 4. Back up the snapshot to a local scratch Restic repo and restore into a clean directory.
export RESTIC_REPOSITORY="${WORK}/restic-repo"
export RESTIC_PASSWORD="scratch-drill-restic-password"
export RESTIC_CACHE_DIR="${WORK}/restic-cache"
mkdir -p "$RESTIC_CACHE_DIR"

restic init >/dev/null
restic backup "$SNAPSHOT_DIR" --tag atuin >/dev/null
restic check >/dev/null

RESTORE_TARGET="${WORK}/restored"
mkdir -p "$RESTORE_TARGET"
restic restore latest --target "$RESTORE_TARGET" >/dev/null

RESTORED_DB="${RESTORE_TARGET}${SNAPSHOT_DIR}/atuin-server.db"
if [ ! -f "$RESTORED_DB" ]; then
	echo "Restored DB missing at expected path: $RESTORED_DB" >&2
	exit 1
fi

# 5. Run the production restore-verification script against the restored SQLite DB.
"$ATUIN_VERIFY_RESTORE_BIN" "$RESTORED_DB"

# 6. Boot server #2 from the restored SQLite DB with registration CLOSED.
SRV2_DIR="${WORK}/srv2"
mkdir -p "${SRV2_DIR}/cfg"
cp "$RESTORED_DB" "${SRV2_DIR}/atuin-server.db"
SRV2_PORT="$(free_port)"

ATUIN_HOST="127.0.0.1" \
	ATUIN_PORT="$SRV2_PORT" \
	ATUIN_OPEN_REGISTRATION="false" \
	ATUIN_CONFIG_DIR="${SRV2_DIR}/cfg" \
	ATUIN_DB_URI="sqlite://${SRV2_DIR}/atuin-server.db" \
	ATUIN_METRICS__ENABLE="false" \
	atuin-server start >"${SRV2_DIR}/server.log" 2>&1 &
SRV2_PID="$!"
wait_healthy "$SRV2_PORT" "$SRV2_PID" "${SRV2_DIR}/server.log"

# 7. Verify closed registration rejects new users on server #2.
UNAUTH_CFG="${WORK}/unauth/cfg"
UNAUTH_DATA="${WORK}/unauth/data"
write_client_config "$UNAUTH_CFG" "$UNAUTH_DATA" "$SRV2_PORT"

if HOME="${WORK}/unauth" ATUIN_CONFIG_DIR="$UNAUTH_CFG" \
	atuin register -u "intruder" -e "intruder@example.test" -p "nope-1234" >/dev/null 2>&1; then
	echo "Expected registration to be rejected when ATUIN_OPEN_REGISTRATION=false" >&2
	exit 1
fi

# 8. Log in from a disposable fresh client using the escrowed key and retrieve the marker.
CLIENT2_CFG="${WORK}/client2/cfg"
CLIENT2_DATA="${WORK}/client2/data"
write_client_config "$CLIENT2_CFG" "$CLIENT2_DATA" "$SRV2_PORT"

HOME="${WORK}/client2" \
	ATUIN_CONFIG_DIR="$CLIENT2_CFG" \
	atuin login -u "$TEST_USER" -p "$TEST_PASS" -k "$ESCROWED_KEY" >/dev/null

HOME="${WORK}/client2" \
	ATUIN_CONFIG_DIR="$CLIENT2_CFG" \
	atuin sync -f >/dev/null

FOUND="$(
	HOME="${WORK}/client2" \
		ATUIN_CONFIG_DIR="$CLIENT2_CFG" \
		ATUIN_SESSION="drill-session-2" \
		atuin search --filter-mode global --cmd-only "atuin-sqlite-restore-drill-marker-20261221"
)"
if ! printf '%s\n' "$FOUND" | grep -Fq "$MARKER"; then
	echo "Restored marker not found in disposable client search output: $FOUND" >&2
	exit 1
fi

echo "Atuin SQLite backup and isolated restore drill passed."
