#!/usr/bin/env bash
set -euo pipefail

VALIDATE_DIR="${1:-${VALIDATE_DIR:-}}"
MAX_AGE_SECONDS="${2:-${HOME_ASSISTANT_BACKUP_MAX_AGE_SECONDS:-172800}}"
NOW_EPOCH="${HOME_ASSISTANT_VERIFY_NOW_EPOCH:-$(date +%s)}"

if [ -z "$VALIDATE_DIR" ] || [ ! -d "$VALIDATE_DIR" ]; then
	echo "Restored Home Assistant backup directory not found: ${VALIDATE_DIR:-<unset>}" >&2
	exit 1
fi

if ! [[ $MAX_AGE_SECONDS =~ ^[0-9]+$ ]] || [ "$MAX_AGE_SECONDS" -le 0 ]; then
	echo "Invalid max archive age in seconds: $MAX_AGE_SECONDS" >&2
	exit 1
fi

if ! [[ $NOW_EPOCH =~ ^[0-9]+$ ]]; then
	echo "Invalid current epoch timestamp: $NOW_EPOCH" >&2
	exit 1
fi

# Sort NUL-delimited records by modification time so manual archives with
# later lexicographical names (e.g. pre-*) cannot shadow newer backups.
newest_entry=""
archive_count=0
while IFS= read -r -d '' entry; do
	archive_count=$((archive_count + 1))
	newest_entry="$entry"
done < <(find "$VALIDATE_DIR" -type f -name '*.tar' -printf '%T@\t%p\0' | LC_ALL=C sort -z -t $'\t' -k1,1n)

if [ "$archive_count" -eq 0 ]; then
	echo "No Home Assistant .tar backup archives found in restored snapshot: $VALIDATE_DIR" >&2
	exit 1
fi

newest_path="${newest_entry#*$'\t'}"
newest_mtime="$(stat -c '%Y' "$newest_path")"
age_seconds=$((NOW_EPOCH - newest_mtime))

if [ "$age_seconds" -gt "$MAX_AGE_SECONDS" ]; then
	echo "Newest Home Assistant backup archive is stale: $newest_path (age=${age_seconds}s > max=${MAX_AGE_SECONDS}s)" >&2
	exit 1
fi

if [ ! -s "$newest_path" ]; then
	echo "Newest Home Assistant backup archive is empty: $newest_path" >&2
	exit 1
fi

echo "Verifying archive: $newest_path (age=${age_seconds}s, archives=${archive_count})"
entry_count="$(tar -tf "$newest_path" | wc -l)"
if [ "$entry_count" -eq 0 ]; then
	echo "Newest Home Assistant backup archive has no entries: $newest_path" >&2
	exit 1
fi

echo "Verified Home Assistant backup archive: $newest_path (entries=${entry_count}, age=${age_seconds}s)"
