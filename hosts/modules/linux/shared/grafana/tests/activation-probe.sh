#!/usr/bin/env bash
# Runs the generated activation snippet against a fake passage: provisioning,
# unchanged rewrite (no mtime change), rotation, and missing entry (placeholder).
# Env: SCRIPT and AUDIT_SCRIPT (activation text), PASSAGE (store path of the
# real passage binary to substitute).
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
# shellcheck disable=SC2329
eq_file() { [ "$(cat "$1")" = "$2" ]; }
t() {
	local name=$1
	shift
	if "$@"; then echo "PASS $name"; else
		echo "FAIL $name"
		fail=1
	fi
}

mkdir -p "$work/bin"
shebang="#!$BASH"
{
	echo "$shebang"
	# shellcheck disable=SC2016
	echo '[ -f "$FAKE_STORE/$1" ] && cat "$FAKE_STORE/$1"'
} >"$work/bin/passage"
printf '%s\nexit 0\n' "$shebang" >"$work/bin/chown"
# install -d -m 700 -o u -g g DIR: drop the ownership flags (not root here).
{
	echo "$shebang"
	cat <<'SH'
args=()
while [ $# -gt 0 ]; do case $1 in -o | -g) shift 2 ;; *) args+=("$1"); shift ;; esac; done
exec mkdir -p "${args[@]: -1}"
SH
} >"$work/bin/install"
chmod +x "$work"/bin/*
export FAKE_STORE="$work/store"
mkdir -p "$FAKE_STORE/hosts/falcon/grafana"

sed -e "s|$PASSAGE/bin/passage|$work/bin/passage|g" -e "s|/var/lib/grafana/secrets|$work/secrets|g" "$SCRIPT" >"$work/activate.sh"
run() { PATH="$work/bin:$PATH" bash "$work/activate.sh" 2>"$work/stderr" || {
	echo "activation failed:" >&2
	cat "$work/stderr" >&2; return 1
}; }
file="$work/secrets/discord-webhook"

printf 'https://discord.example.test/api/webhooks/1/TOKEN-A\n' >"$FAKE_STORE/hosts/falcon/grafana/discord-webhook"
run
t provisions-url eq_file "$file" 'https://discord.example.test/api/webhooks/1/TOKEN-A'
t mode-is-0400 test "$(stat -c %a "$file")" = 400
t warns-nothing-when-present test ! -s "$work/stderr"

touch -d '2001-01-01' "$file" 2>/dev/null || true
before=$(stat -c %Y "$file")
run
t unchanged-secret-is-not-rewritten test "$(stat -c %Y "$file")" = "$before"

printf 'https://discord.example.test/api/webhooks/1/TOKEN-B\n' >"$FAKE_STORE/hosts/falcon/grafana/discord-webhook"
run
t rotation-rewrites eq_file "$file" 'https://discord.example.test/api/webhooks/1/TOKEN-B'

rm "$FAKE_STORE/hosts/falcon/grafana/discord-webhook"
run
t missing-entry-keeps-existing-webhook eq_file "$file" 'https://discord.example.test/api/webhooks/1/TOKEN-B'
rm "$file"
run
t missing-entry-writes-placeholder eq_file "$file" 'https://webhook-not-provisioned.invalid/'
t missing-entry-warns-by-name grep -q 'passage secret hosts/falcon/grafana/discord-webhook not found' "$work/stderr"
t warning-does-not-leak-urls bash -c "! grep -q TOKEN '$work/stderr'"
sed -e "s|$PASSAGE/bin/passage|$work/bin/passage|g" -e "s|/var/lib/grafana/secrets|$work/secrets|g" "$AUDIT_SCRIPT" >"$work/activate.sh"
run
audit_file="$work/secrets/audit-discord-webhook"
t audit-missing-entry-writes-own-placeholder eq_file "$audit_file" 'https://webhook-not-provisioned.invalid/'
printf '%s\n' 'https://discord.example.test/api/webhooks/2/TOKEN-C' >"$FAKE_STORE/hosts/falcon/grafana/audit-discord-webhook"
run
t audit-provisions-separate-webhook eq_file "$audit_file" 'https://discord.example.test/api/webhooks/2/TOKEN-C'
t audit-mode-is-0400 test "$(stat -c %a "$audit_file")" = 400
t operational-secret-unchanged eq_file "$file" 'https://webhook-not-provisioned.invalid/'
exit "$fail"
