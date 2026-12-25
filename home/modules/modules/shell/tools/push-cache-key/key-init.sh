# shellcheck shell=bash
# package definition prepends strict mode and exports PASSAGE_AGE, KEY_FILE,
# PASSAGE_ENTRY and PASSAGE.
# usage: push-cache-key-init [--generate | --unlock]
# shellcheck disable=SC2153
key=$KEY_FILE entry=$PASSAGE_ENTRY passage=$PASSAGE mode=${1:-}

if [[ $mode == --unlock ]]; then
	socket=${XDG_RUNTIME_DIR:-}/cache-upload-agent/agent.sock
	if [[ -z ${XDG_RUNTIME_DIR:-} || ! -S $socket ]]; then
		echo 'push-cache-key-init: cache agent is unavailable; check cache-upload-agent.service' >&2
		exit 1
	fi
	SSH_AUTH_SOCK=$socket exec ssh-add -t 8h "$key"
fi

if [[ -e $key ]]; then
	exit 0
fi
umask 077
mkdir -p "$(dirname "$key")"
tmp=$(mktemp "$key.XXXXXX")
trap 'rm -f "$tmp" "$tmp.pub"' EXIT

if "$passage" show "$entry" >"$tmp" 2>/dev/null && [[ -s $tmp ]]; then
	if ! ssh-keygen -l -f "$tmp" >/dev/null || ssh-keygen -y -P '' -f "$tmp" >/dev/null 2>&1; then
		echo 'push-cache-key-init: expected a passphrase-protected SSH key' >&2
		exit 1
	fi
elif [[ $mode == --generate ]]; then
	rm -f "$tmp"
	ssh-keygen -q -t ed25519 -C cache-upload -f "$tmp"
	if ssh-keygen -y -P '' -f "$tmp" >/dev/null 2>&1; then
		echo 'push-cache-key-init: a non-empty passphrase is required' >&2
		exit 1
	fi
	"$passage" insert --multiline --force "$entry" <"$tmp"
	echo "push-cache-key-init: stored the new key in passage at $entry." >&2
	echo "Authorize this public key using the cache upload setup instructions:" >&2
	cat "$tmp.pub" >&2
else
	echo "push-cache-key-init: passage entry $entry not found; run push-cache-key-init --generate once" >&2
	exit 1
fi
chmod 600 "$tmp"
mv "$tmp" "$key"
if [[ -f $tmp.pub ]]; then
	mv "$tmp.pub" "$key.pub"
fi
