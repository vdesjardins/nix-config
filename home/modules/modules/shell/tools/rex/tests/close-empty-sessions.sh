# shellcheck shell=bash
# Usage: close-empty-sessions.sh EXEC_START
set -euo pipefail

export REX_SERVER="unix://$XDG_RUNTIME_DIR/test.sock"
rex() { command rex --autostart=false "$@"; }

rex server run --listen "$REX_SERVER" --state-dir "$TMPDIR/state" >server.log 2>&1 &
server=$!
watcher=
trap 'kill $server $watcher 2>/dev/null || true; cat server.log watcher.log 2>/dev/null' EXIT

for _ in $(seq 50); do
	rex ls >/dev/null 2>&1 && break
	sleep 0.2
done

# The build sandbox has no login shell, so every terminal names its program.
new_session() { rex new "$1" --json -- sleep 600; }
session_id() { rex ls --json | jq -r --arg l "$1" '.sessions[]? | select(.label == $l) | .session_id'; }
first_window() { rex window ls -s "$1" --json | jq -r '.windows[0].window_id'; }
close_first_window() { rex window close -s "$1" "$(first_window "$1")" >/dev/null; }
labels() { rex ls --json | jq -r '[.sessions[]?.label] | sort | join(" ")'; }
expect_labels() {
	for _ in $(seq 100); do
		[[ $(labels) == "$1" ]] && return
		sleep 0.2
	done
	echo "expected sessions '$1', got '$(labels)'" >&2
	return 1
}

new_session leftover >/dev/null
close_first_window leftover
# Must be protected by undo although it predates the watcher.
new_session preexisting >preexisting.json

$1 >watcher.log 2>&1 &
watcher=$!
expect_labels "preexisting"

rex api call session.create '{"label":"new"}' >/dev/null
new_session detached >detached.json
rex api call -s detached session.detach_block \
	"{\"block_id\":\"$(jq -r '.initial_windows[0].block_ids[0]' detached.json)\"}" >/dev/null
new_session two >/dev/null
rex window new -s two --json -- sleep 600 >/dev/null
close_first_window two
new_session source >/dev/null
new_session target >/dev/null
rex api call -s source session.transfer_window \
	"{\"window_id\":\"$(first_window source)\",\"to_session_id\":\"$(session_id target)\"}" >/dev/null
new_session closed >/dev/null
close_first_window closed
rex new exited --json -- sh -c 'sleep 1' >/dev/null

# Closes the only window of a new session with undo, as the app does, and
# reports whether the session outlives the grace period.
undo_script() {
	[[ -e $1.json ]] || new_session "$1" >"$1.json"
	cat >"$1.lua" <<LUA
local session_id = "$(jq -r .session_id "$1.json")"
rex.call("session.attach", { session_id = session_id })
assert(rex.call("session.close_window", {
  session_id = session_id,
  window_id = "$(jq -r '.initial_windows[0].window_id' "$1.json")",
  undoable_for_secs = $2,
}))
rex.sleep(5)
assert(rex.call("session.view", { session_id = session_id }), "closed during the undo period")
$3
LUA
	rex "do" "$1.lua"
}

undo_script preexisting 60 'assert(rex.call("client.undo_close"))'
undo_script undone 60 'assert(rex.call("client.undo_close"))'
undo_script expired 8 'rex.sleep(8)'

expect_labels "detached new preexisting target two undone"
