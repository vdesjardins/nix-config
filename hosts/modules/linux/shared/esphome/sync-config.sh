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

# Export non-secret `*_entity` references (never passwords/keys) so the
# unprivileged health exporter can verify they still exist in Home Assistant.
if [ -n "${ESPHOME_ENTITY_REFS:-}" ] && [ -f "$ESPHOME_DEST/secrets.yaml" ]; then
	refs_dir="$(dirname "$ESPHOME_ENTITY_REFS")"
	install -d -m 0755 "$refs_dir"
	refs_tmp="$(mktemp "$refs_dir/.entity-refs.XXXXXX")"
	trap 'rm -f "$tmp" "$refs_tmp"' EXIT
	jq -Rn '
		[inputs
		 | select(test("^[A-Za-z_][A-Za-z0-9_]*_entity:[[:space:]]*"))
		 | capture("^(?<k>[A-Za-z_][A-Za-z0-9_]*_entity):[[:space:]]*(?<v>[^#]+)")
		 | .v |= (gsub("^[[:space:]]+|[[:space:]]+$"; "")
		          | sub("^\"(?<x>.*)\"$"; "\(.x)")
		          | sub("^\u0027(?<x>.*)\u0027$"; "\(.x)"))
		 | select(.v != "")
		 | {key: .k, value: .v}
		] | from_entries
	' <"$ESPHOME_DEST/secrets.yaml" >"$refs_tmp"
	chmod 0644 "$refs_tmp"
	mv -f "$refs_tmp" "$ESPHOME_ENTITY_REFS"
fi
