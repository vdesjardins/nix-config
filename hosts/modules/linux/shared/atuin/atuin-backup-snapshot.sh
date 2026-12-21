#!/usr/bin/env bash
set -euo pipefail

DB_PATH="${ATUIN_DB_PATH:-/var/lib/atuin/atuin-server.db}"
SNAPSHOT_DIR="${ATUIN_SNAPSHOT_DIR:-/var/backups/atuin/snapshots}"
SNAPSHOT_NAME="${ATUIN_SNAPSHOT_NAME:-atuin-server.db}"
BUSY_TIMEOUT_MS="${ATUIN_SQLITE_TIMEOUT_MS:-30000}"

if [ ! -f "$DB_PATH" ]; then
	echo "Atuin SQLite database not found: $DB_PATH" >&2
	exit 1
fi

mkdir -p "$SNAPSHOT_DIR"

TMP_FILE="$(mktemp "${SNAPSHOT_DIR}/.${SNAPSHOT_NAME}.tmp.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

# Use SQLite's online backup API with a busy timeout so concurrent WAL writes
# from active Atuin sync clients produce a transactionally consistent snapshot.
sqlite3 "$DB_PATH" \
	".timeout ${BUSY_TIMEOUT_MS}" \
	".backup '${TMP_FILE}'"

INTEGRITY="$(sqlite3 "$TMP_FILE" "PRAGMA integrity_check;")"
if [ "$INTEGRITY" != "ok" ]; then
	echo "SQLite snapshot integrity_check failed: $INTEGRITY" >&2
	exit 1
fi

FK_CHECK="$(sqlite3 "$TMP_FILE" "PRAGMA foreign_key_check;")"
if [ -n "$FK_CHECK" ]; then
	echo "SQLite snapshot foreign_key_check failed: $FK_CHECK" >&2
	exit 1
fi

chmod 640 "$TMP_FILE"
FINAL_PATH="${SNAPSHOT_DIR}/${SNAPSHOT_NAME}"
mv -f "$TMP_FILE" "$FINAL_PATH"
trap - EXIT

SIZE_BYTES="$(stat -c '%s' "$FINAL_PATH")"
USERS_COUNT="$(sqlite3 "$FINAL_PATH" "SELECT COUNT(*) FROM users;" 2>/dev/null || echo "n/a")"
STORE_COUNT="$(sqlite3 "$FINAL_PATH" "SELECT COUNT(*) FROM store;" 2>/dev/null || echo "n/a")"
HISTORY_COUNT="$(sqlite3 "$FINAL_PATH" "SELECT COUNT(*) FROM history;" 2>/dev/null || echo "n/a")"

echo "Snapshot written: ${FINAL_PATH} (bytes=${SIZE_BYTES}, users=${USERS_COUNT}, store=${STORE_COUNT}, history=${HISTORY_COUNT})"
