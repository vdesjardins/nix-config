# shellcheck shell=bash
set -euo pipefail

export STATE=$PWD/state PUSH_CACHE_KEY="$PWD/upload key" PUSH_CACHE_SIGNING_KEY="$PWD/signing-key"
mkdir -p "$STATE"
touch "$PUSH_CACHE_KEY" "$PUSH_CACHE_SIGNING_KEY"
chmod 600 "$PUSH_CACHE_SIGNING_KEY"

NIX_SSHOPTS='-o ControlPath=unsafe' push-cache .#thing
diff "$STATE/copied" - <<'END'
/nix/store/bbb-local-dep
/nix/store/ddd-local-top
END
diff "$STATE/signed" "$STATE/copied"
diff "$STATE/operations" - <<<$'sign\ncopy'
grep -Fxq -- 'copy --to ssh-ng://cache-upload@falcon.cerberus-pollux.ts.net --substitute-on-destination --stdin' "$STATE/copy-args"
grep -Fq -- '-o IdentitiesOnly=yes -o ControlMaster=no -o ControlPath=none -o StrictHostKeyChecking=yes' "$STATE/copy-sshopts"
grep -Fq -- "-i $(printf '%q' "$PUSH_CACHE_KEY")" "$STATE/copy-sshopts"
if grep -q 'unsafe' "$STATE/copy-sshopts"; then exit 1; fi

rm "$STATE/copied"
if FAIL_SIGN=1 push-cache .#thing; then exit 1; fi
[[ ! -e $STATE/copied ]]
if FAIL_COPY=1 push-cache .#thing; then exit 1; fi

export XDG_RUNTIME_DIR=$PWD/runtime SSH_AUTH_SOCK=$PWD/ambient-agent.sock
mkdir -p "$XDG_RUNTIME_DIR/cache-upload-agent"
socket=$XDG_RUNTIME_DIR/cache-upload-agent/agent.sock
ssh-agent -D -a "$socket" >/dev/null &
agent_pid=$!
trap 'kill "$agent_pid"' EXIT
for _ in {1..100}; do
	[[ ! -S $socket ]] || break
	sleep 0.05
done
push-cache --best-effort .#thing
grep -Fq -- "-o IdentityAgent=$socket" "$STATE/copy-sshopts"
grep -q 'BatchMode=yes' "$STATE/copy-sshopts"

for failure in FAIL_COPY FAIL_BUILD FAIL_SIGN; do
	env "$failure=1" push-cache --best-effort .#thing 2>log
	grep -q 'warning: push failed' log
done

rm "$STATE/build-args"
for failure in SSH_DOWN SSH_HANG; do
	env "$failure=1" push-cache --best-effort .#thing 2>log
	grep -q 'not reachable/responding' log
	[[ ! -e $STATE/build-args ]]
done

chmod 644 "$PUSH_CACHE_SIGNING_KEY"
if push-cache .#thing; then exit 1; fi
chmod 600 "$PUSH_CACHE_SIGNING_KEY"
rm "$PUSH_CACHE_KEY"
if push-cache .#thing; then exit 1; fi
push-cache --best-effort .#thing
[[ ! -e $STATE/build-args ]]

status=0
push-cache || status=$?
[[ $status -eq 2 ]]
