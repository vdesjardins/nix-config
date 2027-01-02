#!/usr/bin/env bash
set -euo pipefail

VERIFY_BIN="${HOME_ASSISTANT_VERIFY_RESTORE_BIN:?HOME_ASSISTANT_VERIFY_RESTORE_BIN is required}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

NOW_EPOCH=1800000000

make_valid_tar() {
	local out_path="$1"
	local mtime="$2"
	local stage="${WORK_DIR}/stage"
	rm -rf "$stage"
	mkdir -p "$stage"
	printf '{"slug":"test"}\n' >"${stage}/backup.json"
	tar -cf "$out_path" -C "$stage" backup.json
	touch -d "@${mtime}" "$out_path"
}

assert_fails() {
	local label="$1"
	local expected_err="$2"
	shift 2
	local err_file="${WORK_DIR}/stderr.log"
	if "$@" >/dev/null 2>"$err_file"; then
		echo "FAIL (${label}): expected failure, but command succeeded" >&2
		exit 1
	fi
	if [ -n "$expected_err" ] && ! grep -qF "$expected_err" "$err_file"; then
		echo "FAIL (${label}): stderr did not contain '${expected_err}'" >&2
		cat "$err_file" >&2
		exit 1
	fi
}

# Case 1: Newest archive by mtime is verified even when a manual archive sorts last by name.
case1="${WORK_DIR}/case1/data/home-assistant/config/backups"
mkdir -p "$case1"
make_valid_tar "${case1}/pre-nix-tjo.1-cleanup_2026-12-22_21.04_30349647.tar" $((NOW_EPOCH - 432000))
make_valid_tar "${case1}/Automatic_backup_2026.12.2_2026-12-27_05.30_00000000.tar" $((NOW_EPOCH - 3600))

out1="$(HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "${WORK_DIR}/case1")"
if ! printf '%s\n' "$out1" | grep -qF "Automatic_backup_2026.12.2_2026-12-27_05.30_00000000.tar"; then
	echo "FAIL (case1): expected newest Automatic_backup archive to be verified, got:" >&2
	printf '%s\n' "$out1" >&2
	exit 1
fi
if printf '%s\n' "$out1" | grep -qF "pre-nix-tjo.1-cleanup"; then
	echo "FAIL (case1): should not have verified older manual archive, got:" >&2
	printf '%s\n' "$out1" >&2
	exit 1
fi

# Case 2: Corrupt newest archive fails even when an older last-named archive is valid.
case2="${WORK_DIR}/case2/data/home-assistant/config/backups"
mkdir -p "$case2"
make_valid_tar "${case2}/pre-nix-tjo.1-cleanup_2026-12-22_21.04_30349647.tar" $((NOW_EPOCH - 432000))
printf 'not a valid tar archive\n' >"${case2}/Automatic_backup_2026.12.2_2026-12-27_05.30_00000000.tar"
touch -d "@$((NOW_EPOCH - 3600))" "${case2}/Automatic_backup_2026.12.2_2026-12-27_05.30_00000000.tar"

assert_fails "corrupt-newest" "" \
	env HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "${WORK_DIR}/case2"

# Case 3: Stale newest archive fails (1s past default 48h threshold).
case3="${WORK_DIR}/case3"
mkdir -p "$case3"
make_valid_tar "${case3}/Automatic_backup_stale.tar" $((NOW_EPOCH - 172801))

assert_fails "stale-newest" "stale" \
	env HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "$case3"

# Case 4: Archive exactly at the max age boundary passes.
case4="${WORK_DIR}/case4"
mkdir -p "$case4"
make_valid_tar "${case4}/Automatic_backup_boundary.tar" $((NOW_EPOCH - 172800))

HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "$case4" >/dev/null

# Case 5: Empty (0-byte) newest archive fails.
case5="${WORK_DIR}/case5"
mkdir -p "$case5"
: >"${case5}/Automatic_backup_empty.tar"
touch -d "@$((NOW_EPOCH - 60))" "${case5}/Automatic_backup_empty.tar"

assert_fails "empty-newest" "empty" \
	env HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "$case5"

# Case 6: Directory with no .tar files fails.
case6="${WORK_DIR}/case6"
mkdir -p "$case6"
printf 'ignore me\n' >"${case6}/notes.txt"

assert_fails "no-archives" "No Home Assistant .tar backup archives found" \
	env HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "$case6"

# Case 7: Filenames with spaces in nested directories are handled cleanly.
case7="${WORK_DIR}/case7/data/home-assistant/config/backups"
mkdir -p "$case7"
make_valid_tar "${case7}/Automatic backup 2026-12-27.tar" $((NOW_EPOCH - 120))

out7="$(HOME_ASSISTANT_VERIFY_NOW_EPOCH="$NOW_EPOCH" "$VERIFY_BIN" "${WORK_DIR}/case7")"
if ! printf '%s\n' "$out7" | grep -qF "Automatic backup 2026-12-27.tar"; then
	echo "FAIL (case7): expected spaced archive name to be verified, got:" >&2
	printf '%s\n' "$out7" >&2
	exit 1
fi

echo "All Home Assistant restore verification tests passed."
