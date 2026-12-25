# shellcheck shell=bash
set -euo pipefail
export STATE=$PWD/state
mkdir -p "$STATE/vault"
key=/build/home/.ssh/cache-upload_ed25519
entry="$STATE/vault/hosts/falcon/push-cache/upload-ssh-key"
init() { push-cache-key-init "$@"; }

if init 2>/dev/null; then exit 1; fi
[[ ! -e $key ]]

export SSH_ASKPASS=$PWD/askpass SSH_ASKPASS_REQUIRE=force
printf '#!/bin/sh\nprintf "fixture-passphrase\\n"\n' >"$SSH_ASKPASS"
chmod +x "$SSH_ASKPASS"
init --generate 2>log
grep -q '^ssh-ed25519 ' log
[[ $(stat -c %a "$key") == 600 ]]
diff "$entry" "$key"
if ssh-keygen -y -P '' -f "$key" >/dev/null 2>&1; then exit 1; fi
ssh-keygen -y -P fixture-passphrase -f "$key" | diff - "$key.pub"

export XDG_RUNTIME_DIR=$PWD/runtime
export SSH_AUTH_SOCK=$PWD/ambient-agent.sock
if init --unlock 2>/dev/null; then exit 1; fi
mkdir -p "$XDG_RUNTIME_DIR/cache-upload-agent"
socket=$XDG_RUNTIME_DIR/cache-upload-agent/agent.sock
ssh-agent -D -a "$socket" >/dev/null &
agent_pid=$!
trap 'kill "$agent_pid"' EXIT
for _ in {1..100}; do
	[[ ! -S $socket ]] || break
	sleep 0.05
done
init --unlock
SSH_AUTH_SOCK=$socket ssh-add -l | grep -q 'cache-upload'

rm "$key" "$key.pub"
init
diff "$entry" "$key"
[[ $(stat -c %a "$key") == 600 ]]

rm "$key" "$entry"
ssh-keygen -q -t ed25519 -N '' -f "$entry"
if init 2>/dev/null; then exit 1; fi
[[ ! -e $key ]]

rm "$entry" "$entry.pub"
printf '#!/bin/sh\necho\n' >"$SSH_ASKPASS"
if init --generate 2>/dev/null; then exit 1; fi
[[ ! -e $key && ! -e $entry ]]
