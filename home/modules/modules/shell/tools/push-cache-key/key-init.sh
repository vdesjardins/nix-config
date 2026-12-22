# shellcheck shell=bash
# package definition prepends strict mode and exports PASSAGE_AGE, KEY_FILE,
# PASSAGE_ENTRY and PASSAGE.
# usage: push-cache-key-init [--generate]
# shellcheck disable=SC2153
key=$KEY_FILE entry=$PASSAGE_ENTRY passage=$PASSAGE mode=${1:-}

if [[ -e $key ]]; then
	exit 0
fi
umask 077
mkdir -p "$(dirname "$key")"
tmp=$(mktemp "$key.XXXXXX")
trap 'rm -f "$tmp" "$tmp.pub"' EXIT

if "$passage" show "$entry" >"$tmp" 2>/dev/null && [[ -s $tmp ]]; then
	:
elif [[ $mode == --generate ]]; then
	rm -f "$tmp"
	ssh-keygen -q -t ed25519 -N '' -C push-cache -f "$tmp"
	"$passage" insert --multiline --force "$entry" <"$tmp"
	echo "push-cache-key-init: stored the new key in passage at $entry." >&2
	echo "Add this line to hosts/modules/linux/shared/push-cache.pub and deploy falcon:" >&2
	cat "$tmp.pub" >&2
else
	echo "push-cache-key-init: passage entry $entry not found; run push-cache-key-init --generate once" >&2
	exit 1
fi
chmod 600 "$tmp"
mv "$tmp" "$key"
ssh-keygen -y -f "$key" >"$key.pub"
