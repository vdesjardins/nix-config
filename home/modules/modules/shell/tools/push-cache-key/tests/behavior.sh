# shellcheck shell=bash
set -euo pipefail
export STATE=$PWD/state
mkdir -p "$STATE/vault"
key=/build/home/.ssh/push-cache_ed25519
init() { push-cache-key-init "$@"; }

# Without a vault entry the plain run fails and installs nothing.
if init 2>/dev/null; then exit 1; fi
[[ ! -e $key ]]

# --generate stores the key in the vault, installs it and prints the public key.
init --generate 2>log
grep -q '^ssh-ed25519 ' log
[[ $(stat -c %a "$key") == 600 ]]
diff "$STATE/vault/hosts/falcon/push-cache/ssh-key" "$key"
diff <(ssh-keygen -y -f "$key") "$key.pub"

# A fresh machine restores the same key from the vault without generating.
rm "$key" "$key.pub"
init
ssh-keygen -y -f "$key" | diff - "$key.pub"
before=$(cat "$key")

# An installed key is never replaced.
init --generate 2>/dev/null
[[ $before == "$(cat "$key")" ]]
