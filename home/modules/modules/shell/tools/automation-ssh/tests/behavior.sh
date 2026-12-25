# shellcheck shell=bash
set -euo pipefail

export XDG_RUNTIME_DIR=$PWD/runtime XDG_STATE_HOME=$PWD/state SSH_AUTH_SOCK=$PWD/other-agent
export FIXTURE=$PWD
socket="$XDG_RUNTIME_DIR/automation-ssh-agent/agent.sock"
mkdir -p "$(dirname "$socket")" bin
export PATH=$PWD/bin:$PATH
ssh-keygen -q -t ed25519 -N fixture-password -f "$PWD/software-key"
mv "$PWD/software-key.pub" "$PWD/fixture-public-key"
jq -n --arg key "$PWD/software-key" '{fixture:{keyFile:$key}}' >manifest.json

{
	printf '#!/bin/bash\nset -euo pipefail\nmanifest=%q\nsocket_suffix=%q\naskpass=%q\n' \
		"$PWD/manifest.json" automation-ssh-agent/agent.sock "$PWD/bin/askpass"
	cat "${source:?test source is required}"
} >bin/client
cat >bin/systemctl <<'SCRIPT'
#!/bin/bash
printf '%s\n' "$*" >>"$FIXTURE/requests"
SCRIPT
cat >bin/askpass <<'SCRIPT'
#!/bin/bash
echo prompt >>"$FIXTURE/prompts"
sleep .25
echo fixture-password
SCRIPT
printf '#!/bin/bash\nexit 0\n' >bin/notify-send
sed -i "1c#!$(command -v bash)" bin/*
chmod +x bin/*

ssh-agent -D -a "$socket" >/dev/null &
agent_pid=$!
trap 'kill "$agent_pid"' EXIT
for _ in {1..100}; do
	[[ ! -S $socket ]] || break
	sleep 0.05
done

if client ready fixture; then exit 1; fi
client request fixture
client request fixture
grep -Fxq -- '--user --no-block start automation-ssh-unlock@fixture.service' requests
[[ ! -e prompts ]]
env -u DISPLAY -u WAYLAND_DISPLAY client prompt fixture
[[ ! -e prompts ]]
client status fixture | grep -Fq 'No desktop available'

export DISPLAY=:test
pids=()
for _ in {1..6}; do
	client prompt fixture &
	pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
[[ $(wc -l <prompts) == 1 ]]
client ready fixture
client request fixture
[[ $(wc -l <requests) == 2 ]]
[[ $SSH_AUTH_SOCK == "$PWD/other-agent" ]]
SSH_AUTH_SOCK=$socket ssh-add -T "$PWD/fixture-public-key"
client report fixture success 'Fixture operation completed.'
status=$(client status fixture)
grep -Fq 'unlocked (no timer)' <<<"$status"
grep -Fq 'Fixture operation completed.' <<<"$status"
if client request missing; then exit 1; fi
if client socket fixture /some/other/key; then exit 1; fi
