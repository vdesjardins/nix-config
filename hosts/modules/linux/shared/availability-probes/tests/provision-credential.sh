# shellcheck shell=bash
# Usage: provision-credential.sh <script>
set -eu
script=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

printf '#!%s\n' "$(command -v bash)" >"$work/passage"
cat >>"$work/passage" <<'FAKE'
[ -f "$FAKE_STORE" ] && cat "$FAKE_STORE"
FAKE
chmod +x "$work/passage"
export FAKE_STORE="$work/store"
target="$work/secrets/frigate"

provision() { bash "$script" "$work/passage" hosts/test/frigate "$target" 2>"$work/stderr"; }

provision
[ -f "$target" ] && [ ! -s "$target" ]
grep -q 'hosts/test/frigate not found' "$work/stderr"

printf 'probe:s3cret\nnote\n' >"$FAKE_STORE"
provision
[ "$(cat "$target")" = probe:s3cret ]
[ "$(stat -c %a "$target")" = 600 ]
[ "$(stat -c %a "$work/secrets")" = 700 ]

inode=$(stat -c %i "$target")
provision
[ "$(stat -c %i "$target")" = "$inode" ]

rm "$FAKE_STORE"
provision
[ "$(cat "$target")" = probe:s3cret ]
if grep -q s3cret "$work/stderr"; then exit 1; fi
