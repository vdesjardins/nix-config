#!/usr/bin/env bash
# Runs passage-env against a fake passage binary.
set -euo pipefail

bash_bin=$1
cat >"$TMPDIR/passage" <<STUB
#!$bash_bin
case \$1 in
apis/present) echo "stored value" ;;
apis/empty) ;;
*) echo "not in store" >&2; exit 1 ;;
esac
STUB
chmod +x "$TMPDIR/passage"
export PASSAGE_BIN="$TMPDIR/passage"
unset TOKEN OTHER

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

# shellcheck disable=SC2016
show='printf "%s|%s" "${TOKEN-unset}" "${OTHER-unset}"'

out=$(passage-env TOKEN=apis/present -- "$bash_bin" -c "$show")
[[ $out == "stored value|unset" ]] || fail "value not exported: $out"
[[ -z ${TOKEN-} ]] || fail "value leaked into the caller"

out=$(TOKEN=preset passage-env TOKEN=apis/present -- "$bash_bin" -c "$show")
[[ $out == "preset|unset" ]] || fail "preset value overwritten: $out"

for entry in apis/missing apis/empty; do
	out=$(passage-env TOKEN=$entry OTHER=apis/present -- "$bash_bin" -c "$show" 2>"$TMPDIR/err")
	[[ $out == "unset|stored value" ]] || fail "$entry: $out"
	grep -q "cannot read passage entry $entry" "$TMPDIR/err" || fail "$entry: no warning"
done

out=$(PASSAGE_ENV_REQUIRE_ALL=1 TOKEN=preset passage-env TOKEN=apis/present -- "$bash_bin" -c "$show")
[[ $out == "stored value|unset" ]] || fail "required credential was inherited"
for entry in apis/missing apis/empty; do
	status=0
	out=$(PASSAGE_ENV_REQUIRE_ALL=1 TOKEN=preset passage-env TOKEN=$entry -- "$bash_bin" -c "$show" 2>"$TMPDIR/err") || status=$?
	[[ $status == 1 && -z $out ]] || fail "$entry: required credential did not stop launch"
done

# shellcheck disable=SC2016
out=$(passage-env -- "$bash_bin" -c 'printf "%s,%s" "$0" "$1"' "a b" c)
[[ $out == "a b,c" ]] || fail "arguments not preserved: $out"

for bad in "" "TOKEN=apis/present" "nonsense --" "--"; do
	status=0
	# shellcheck disable=SC2086
	passage-env $bad >/dev/null 2>&1 || status=$?
	[[ $status == 2 ]] || fail "'$bad' exited $status"
done
