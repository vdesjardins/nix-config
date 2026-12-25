# shellcheck shell=bash
# package definition prepends strict mode and exports KEY_FILE, KEY_NAME,
# PASSAGE_ENTRY, PASSAGE and PASSAGE_AGE.
# shellcheck disable=SC2153
key=$KEY_FILE name=$KEY_NAME entry=$PASSAGE_ENTRY passage=$PASSAGE
store=${PASSAGE_DIR:-$HOME/.passage/store}
# Looking for the file, not decrypting it: a failed decryption must never be
# mistaken for a missing entry and replace the backed-up key.
stored=$store/$entry.age

public() {
	nix --extra-experimental-features nix-command key convert-secret-to-public <"$1"
}

if [[ ! -d $store ]]; then
	echo "push-cache-signing-key-init: no passage store at $store" >&2
	exit 1
fi

if [[ -e $key ]]; then
	if [[ ! -e $stored ]]; then
		"$passage" insert --multiline "$entry" <"$key" >/dev/null
		echo "push-cache-signing-key-init: backed up $key in passage at $entry." >&2
	fi
	exit 0
fi

umask 077
mkdir -p "$(dirname "$key")"
tmp=$(mktemp "$key.XXXXXX")
trap 'rm -f "$tmp"' EXIT

if [[ -e $stored ]]; then
	"$passage" show "$entry" >"$tmp"
	public "$tmp" >/dev/null
else
	nix --extra-experimental-features nix-command key generate-secret --key-name "$name" >"$tmp"
	"$passage" insert --multiline "$entry" <"$tmp" >/dev/null
	echo "push-cache-signing-key-init: stored a new key in passage at $entry." >&2
	echo "Declare its public key on the cache host:" >&2
	public "$tmp" >&2
fi
chmod 600 "$tmp"
mv "$tmp" "$key"
