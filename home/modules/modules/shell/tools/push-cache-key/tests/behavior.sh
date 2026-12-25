# shellcheck shell=bash
set -euo pipefail
export STATE=$PWD/state
mkdir -p "$STATE/vault"
key=/build/home/.ssh/cache-upload_ed25519
entry="$STATE/vault/hosts/falcon/push-cache/upload-ssh-key.age"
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

export PASSAGE_DIR=$STATE/vault NIX_STATE_DIR=$PWD/nix-state NIX_CONF_DIR=$PWD/nix-conf
signing=/build/home/.config/push-cache/signing-key
backup=$STATE/vault/hosts/falcon/push-cache/signing-keys/cache-upload-test.age

push-cache-signing-key-init 2>log
[[ $(stat -c %a "$signing") == 600 ]]
grep -q '^cache-upload-test:' "$signing"
diff "$backup" "$signing"
grep -q '^cache-upload-test:' log
if grep -Fqf "$signing" log; then exit 1; fi

cp "$signing" original
rm "$signing"
push-cache-signing-key-init
diff original "$signing"

# An entry that cannot be decrypted is never replaced by a new key.
rm "$signing"
if FAIL_DECRYPT=1 push-cache-signing-key-init; then exit 1; fi
[[ ! -e $signing ]]
diff original "$backup"

# A key created by hand gets backed up, not replaced.
cp original "$signing"
rm "$backup"
push-cache-signing-key-init
diff original "$signing"
diff original "$backup"

rm "$signing"
if PASSAGE_DIR=$PWD/absent push-cache-signing-key-init; then exit 1; fi
[[ ! -e $signing ]]
