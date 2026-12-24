# shellcheck shell=bash
export RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-sftp:admin@10.0.0.50:/home/admin/backups/agent-state}"
export RESTIC_PASSWORD_COMMAND="${RESTIC_PASSWORD_COMMAND:-passage hosts/v/backups/bookmarks/restic}"

umask 077
stage="${XDG_CACHE_HOME:-$HOME/.cache}/agent-state-backup"
# The staging tree holds credentials, so it never outlives the run.
trap 'rm -rf "$stage"' EXIT
rm -rf "$stage"
mkdir -p "$stage"

status=0
python3 "$STAGE_SCRIPT" "$HOME" "$stage" "$PATHS_FILE" "$EXCLUDES_FILE" || status=$?
# 3 means some files were unreadable: back up the rest, then report failure.
if [ "$status" != 0 ] && [ "$status" != 3 ]; then
	exit "$status"
fi

if ! restic cat config >/dev/null 2>&1; then
	restic init
fi
# Run from inside the tree so snapshot paths do not depend on the home path.
(cd "$stage" && restic backup --tag agent-state .)
restic check

if [ "$status" != 0 ]; then
	echo "Backup is incomplete: see the files listed as not copied above." >&2
fi
exit "$status"
