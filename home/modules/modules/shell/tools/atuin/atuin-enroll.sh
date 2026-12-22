#!/usr/bin/env bash
# Enrolls this host with the Atuin sync server using credentials from the vault.
# Idempotent: an existing session, key, or database is never replaced.
data_dir="${ATUIN_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/atuin}"
key_file="$data_dir/key"
import_marker="$data_dir/.enroll-imported"
enrolled_marker="$data_dir/.enrolled"

atuin() { "$ATUIN_BIN" "$@"; }
normalize() { tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; }

# The session token lives in Atuin's meta store, so ask the server.
if atuin status >/dev/null 2>&1; then
	echo "atuin-enroll: already logged in; syncing"
	mkdir -p "$data_dir"
	touch "$enrolled_marker"
	atuin sync
	exit 0
fi

password="$("$ATUIN_ENROLL_PASSAGE" show "$ATUIN_ENROLL_PASSWORD_ENTRY")"
key="$("$ATUIN_ENROLL_PASSAGE" show "$ATUIN_ENROLL_KEY_ENTRY" | normalize)"
if [ -z "$password" ] || [ -z "$key" ]; then
	echo "atuin-enroll: empty vault credential" >&2
	exit 1
fi

# A key already on disk protects data that was encrypted with it; a different
# vault key means this host holds another identity, so stop rather than replace it.
if [ -s "$key_file" ]; then
	current="$(atuin key | normalize)"
	if [ "$current" != "$key" ]; then
		echo "atuin-enroll: existing key at $key_file differs from the vault key; refusing to overwrite" >&2
		exit 1
	fi
fi

if [ "$ATUIN_ENROLL_IMPORT" = 1 ] && [ ! -e "$import_marker" ]; then
	atuin import auto
	mkdir -p "$data_dir"
	touch "$import_marker"
fi

export ATUIN_PASSWORD="$password" ATUIN_ENCRYPTION_KEY="$key"
atuin login --username "$ATUIN_ENROLL_USERNAME"
unset ATUIN_PASSWORD ATUIN_ENCRYPTION_KEY

atuin sync
atuin status
mkdir -p "$data_dir"
touch "$enrolled_marker"
