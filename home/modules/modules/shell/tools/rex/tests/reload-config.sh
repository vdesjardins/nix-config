#!/usr/bin/env bash
# Runs the activation script against a fake rex binary.
set -eu

script=$1
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

printf '#!%s\n' "$BASH" >"$work/rex"
cat >>"$work/rex" <<'FAKE'
echo "$*" >>"$FAKE_LOG"
case "$*" in
  *"config check"*)
    [ "${FAKE_CHECK:-ok}" = ok ] && exit 0
    echo "init.lua:1: syntax error" && exit 1
    ;;
  *"config reload"*)
    case "${FAKE_RELOAD:-ok}" in
      ok) echo "generation 8" ;;
      noserver) echo "no Rex server is running" >&2; exit 4 ;;
      mismatch) echo "server speaks an older API" >&2; exit 2 ;;
      hang) sleep 60 ;;
    esac
    exit $?
    ;;
esac
FAKE
chmod +x "$work/rex"

export REX_BIN="$work/rex" REX_CONFIG="$work/init.lua" STATE_FILE="$work/state/reloaded-config" FAKE_LOG="$work/log"
: >"$FAKE_LOG"

run() { CONFIG_ID=$1 bash "$script" 2>"$work/err" >"$work/out"; }
calls() { grep -c "config $1" "$FAKE_LOG" || true; }
fail() {
	echo "FAIL: $1" >&2; exit 1
}

# A changed config is checked, reloaded and remembered.
run id1 || fail "exit status"
[ "$(calls check)" = 1 ] && [ "$(calls reload)" = 1 ] || fail "first run should check and reload once"
[ "$(cat "$STATE_FILE")" = id1 ] || fail "state not recorded"
grep -q -- '--autostart=false' "$FAKE_LOG" || fail "must never autostart a server"

# An unchanged config does nothing.
run id1
[ "$(calls check)" = 1 ] && [ "$(calls reload)" = 1 ] || fail "unchanged config must not reload"

# A failing check keeps the server untouched, reports, and still succeeds.
FAKE_CHECK=bad run id2 || fail "failed check must not fail activation"
[ "$(calls reload)" = 1 ] || fail "must not reload after failed check"
grep -q 'syntax error' "$work/err" || fail "failed check not reported"
[ "$(cat "$STATE_FILE")" = id1 ] || fail "state must not advance on failed check"

# No running server is silent and does not record state.
FAKE_RELOAD=noserver run id2 || fail "no server must not fail"
[ ! -s "$work/err" ] || fail "no server must be silent"
[ "$(cat "$STATE_FILE")" = id1 ] || fail "state must not advance without a server"

# A version mismatch is reported without failing, and is retried next time.
FAKE_RELOAD=mismatch run id2 || fail "mismatch must not fail"
grep -q 'could not reload' "$work/err" || fail "mismatch not reported"
[ "$(cat "$STATE_FILE")" = id1 ] || fail "state must not advance on mismatch"

# A hung server cannot hang the switch.
sed 's/timeout --kill-after=2 15/timeout --kill-after=1 1/' "$script" >"$work/fast.sh"
start=$(date +%s)
FAKE_RELOAD=hang CONFIG_ID=id2 bash "$work/fast.sh" 2>/dev/null || fail "hang must not fail"
[ $(($(date +%s) - start)) -lt 10 ] || fail "hung reload was not bounded"

# A missing binary is silent.
REX_BIN="$work/missing" run id3 || fail "missing binary must not fail"
[ ! -s "$work/err" ] || fail "missing binary must be silent"

echo ok
