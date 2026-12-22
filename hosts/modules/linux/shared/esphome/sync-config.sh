#!/usr/bin/env bash
set -euo pipefail
# Expects: ESPHOME_SRC (read-only config tree), ESPHOME_DEST (config directory
# mounted into the container), ESPHOME_SECRETS_ENTRIES (newline-separated passage
# entries, concatenated into secrets.yaml). Never deletes build output
# (.esphome) in ESPHOME_DEST.
umask 077
install -d -m 0755 "$ESPHOME_DEST"

for src in "$ESPHOME_SRC"/*; do
	[ -f "$src" ] || continue
	install -m 0644 "$src" "$ESPHOME_DEST/$(basename "$src")"
done

tmp="$(mktemp "$ESPHOME_DEST/.secrets.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

complete=1
while IFS= read -r entry; do
	[ -n "$entry" ] || continue
	if part="$(passage "$entry" 2>/dev/null)" && [ -n "$part" ]; then
		printf '%s\n' "$part" >>"$tmp"
	else
		echo "esphome: could not read passage entry $entry" >&2
		complete=0
	fi
done <<<"$ESPHOME_SECRETS_ENTRIES"

# secrets.yaml is one flat namespace: a key defined twice is a mistake.
duplicates="$(grep -oE '^[A-Za-z_][A-Za-z0-9_]*:' "$tmp" | sort | uniq -d || true)"
if [ -n "$duplicates" ]; then
	echo "esphome: duplicate secret keys across entries: $(echo "$duplicates" | tr -d ':' | tr '\n' ' ')" >&2
	complete=0
fi

# Fail soft: keep the secrets file that is already there rather than stop the
# container or write a partial file.
if [ "$complete" = 1 ]; then
	chmod 0600 "$tmp"
	mv -f "$tmp" "$ESPHOME_DEST/secrets.yaml"
else
	echo "esphome: keeping existing secrets.yaml" >&2
fi
