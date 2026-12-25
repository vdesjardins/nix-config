# shellcheck shell=bash
set -euo pipefail

export XDG_STATE_HOME=$PWD/xdg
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

rm "$STATE/build-args"
MANAGED_AGENT=1 LOCKED_KEY=1 push-cache --best-effort .#thing 2>log
[[ -e $STATE/unlock-requested && ! -e $STATE/build-args ]]
grep -Fxq failure "$STATE/agent-reports"
grep -Fq 'requested unlock' log

MANAGED_AGENT=1 push-cache --best-effort .#thing
grep -Fq -- "-o IdentityAgent=$STATE/agent.sock" "$STATE/copy-sshopts"
grep -q 'BatchMode=yes' "$STATE/copy-sshopts"
grep -Fxq success "$STATE/agent-reports"

failure_log=$XDG_STATE_HOME/push-cache/last-failure.log
for failure in FAIL_COPY:upload FAIL_BUILD:build FAIL_SIGN:sign; do
	rm -f "$STATE/agent-messages"
	env "${failure%:*}=1" MANAGED_AGENT=1 push-cache --best-effort .#thing 2>log
	grep -q 'warning: push failed' log
	grep -q "^Cache warming failed at ${failure#*:}[:.]" "$STATE/agent-messages"
	grep -Fq "Log: $failure_log" "$STATE/agent-messages"
	grep -Fxq "push-cache: stage: ${failure#*:}" "$failure_log"
done
# The signing error stays in the private log, never in the notification.
grep -Fq fake-key-material "$failure_log"
if grep -q fake-key-material "$STATE/agent-messages"; then exit 1; fi

rm "$STATE/agent-messages"
env FAIL_BUILD=1 MANAGED_AGENT=1 push-cache --best-effort .#thing
grep -Fq 'at build: error: builder failed.' "$STATE/agent-messages"

rm "$STATE/agent-messages"
MANAGED_AGENT=1 PUSH_CACHE_SIGNING_KEY="$PWD/absent" push-cache --best-effort .#thing
grep -Fq "at setup: push-cache: signing key not found: $PWD/absent" "$STATE/agent-messages"
[[ $(stat -c %a "$failure_log") == 600 ]]
[[ -z $(find "$XDG_STATE_HOME/push-cache" -name '.run.*') ]]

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
