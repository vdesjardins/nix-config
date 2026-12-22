# shellcheck shell=bash
set -euo pipefail

export STATE=$PWD/state PUSH_CACHE_GCROOTS="$PWD/gc roots"
mkdir -p "$STATE" "$PUSH_CACHE_GCROOTS"
roots() {
	find "$PUSH_CACHE_GCROOTS" -mindepth 1 -printf '%f\n' | sort
}
today=$(date -u +%Y%m%d)
recent=$(date -u -d '29 days ago' +%Y%m%d)
old=$(date -u -d '31 days ago' +%Y%m%d)
for name in "push-cache-$old-x" "push-cache-$recent-x" "leaf-reader" "other-$old-x"; do
	ln -s /nix/store/zzz "$PUSH_CACHE_GCROOTS/$name"
done

push-cache .#thing

diff "$STATE/copied" - <<'END'
/nix/store/bbb-local-dep
/nix/store/ddd-local-top
END
grep -q -- '--to ssh-ng://admin@falcon.cerberus-pollux.ts.net ' "$STATE/copy-args"
grep -q -- '--substitute-on-destination --no-check-sigs' "$STATE/copy-args"
grep -qx admin@falcon.cerberus-pollux.ts.net "$STATE/ssh-hosts"

expected=$(printf '%s\n' leaf-reader "other-$old-x" "push-cache-$recent-x" \
	"push-cache-$today-bbb-local-dep" "push-cache-$today-ddd-local-top" | sort)
diff <(roots) - <<<"$expected"

push-cache .#thing
diff <(roots) - <<<"$expected"

# A failed copy fails the command and never touches the roots.
rm "$STATE/ssh-hosts"
if FAIL_COPY=1 push-cache .#thing; then exit 1; fi
[[ ! -e $STATE/ssh-hosts ]]

# Best effort: the same push, but every problem is a warning and exit 0.
rm "$STATE/copied"
push-cache --best-effort .#thing
[[ -s $STATE/copied ]]
diff <(roots) - <<<"$expected"

for failure in FAIL_COPY FAIL_BUILD; do
	env "$failure=1" push-cache --best-effort .#thing 2>log
	grep -q 'warning: push failed' log
done

# An unusable server is reported before anything is built.
for failure in SSH_DOWN SSH_HANG; do
	rm "$STATE/build-args"
	start=$SECONDS
	env "$failure=1" push-cache --best-effort .#thing 2>log
	grep -q 'not reachable/responding' log
	[[ ! -e $STATE/build-args ]]
	((SECONDS - start < 30))
	touch "$STATE/build-args"
done

# A dedicated push key is selected without agent or shared connections, and
# since its authorized_keys entry only allows the nix daemon, no roots are made.
export PUSH_CACHE_KEY=$PWD/push key
touch "$PUSH_CACHE_KEY"
rm -f "$STATE/ssh-hosts" "$STATE/ssh-opts"
before=$(roots)
rm "$PUSH_CACHE_GCROOTS/push-cache-$today-ddd-local-top"
push-cache .#thing 2>log
grep -q -- "-i $PUSH_CACHE_KEY -o IdentitiesOnly=yes -o IdentityAgent=none -o ControlMaster=no -o ControlPath=none" "$STATE/copy-sshopts"
[[ ! -e $STATE/ssh-hosts ]]
[[ ! -e $PUSH_CACHE_GCROOTS/push-cache-$today-ddd-local-top ]]
[[ $before != "$(roots)" ]]
rm "$STATE/copy-sshopts"
push-cache --best-effort .#thing 2>log
grep -q -- "-i $PUSH_CACHE_KEY -o IdentitiesOnly=yes" "$STATE/copy-sshopts"
grep -q -- '^-i ' "$STATE/ssh-opts"
grep -q -- 'BatchMode=yes' "$STATE/copy-sshopts"
unset PUSH_CACHE_KEY

status=0
push-cache || status=$?
[[ $status -eq 2 ]]
