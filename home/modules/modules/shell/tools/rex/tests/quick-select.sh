# shellcheck shell=bash
# Usage: quick-select.sh QUICK_SELECT_LUA
# Drives the action on a real server: the Lua, the picker and the Rex API.
# The single-quoted conditions are expanded by wait_for.
# shellcheck disable=SC2016
set -euo pipefail

export REX_SERVER="unix://$XDG_RUNTIME_DIR/test.sock"
rex() { command rex --autostart=false "$@"; }

rex server run --listen "$REX_SERVER" --state-dir "$TMPDIR/state" >server.log 2>&1 &
server=$!
events=
trap 'kill $server $events 2>/dev/null || true; cat server.log 2>/dev/null' EXIT

wait_for() {
	for _ in $(seq 100); do
		eval "$1" >/dev/null 2>&1 && return
		sleep 0.2
	done
	echo "timed out waiting for: $1" >&2
	return 1
}
wait_for 'rex ls'

url=https://example.com/a/long/path/that/wraps/past/the/eighty/columns/of/the/terminal/end.html
created=$(rex new quick --json -- sh -c "printf 'see $url\n'; exec sleep 600")
session=$(jq -r .session_id <<<"$created")
source=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
rex split -s "$session" -b "$source" --split=below --json -- sleep 600 >/dev/null

overlay() {
	rex api call -s "$session" session.view |
		jq -r '.windows[0].layers[] | select(.kind != "tiled") | .layout.block_id'
}
screen() { rex capture -s "$session" -b "$1" --unwrap; }
open_picker() {
	rex "do" "$1" --action quick_select -s "$session" -b "$source"
	wait_for '[[ -n $(overlay) ]] && screen "$(overlay)" | grep -q attps://'
}

rex events -s "$session" --json >events.jsonl &
events=$!

open_picker "$1"
bounds=$(rex api call -s "$session" session.view |
	jq -c '.windows[0].layers[] | select(.kind != "tiled") | .bounds')
[[ $bounds == "[0,0,1,0.5]" ]] || {
	echo "picker does not cover the source pane: $bounds" >&2
	exit 1
}
rex send-key -s "$session" -b "$(overlay)" escape
wait_for '[[ -z $(overlay) ]]'
if grep -q clipboard_written events.jsonl; then
	echo "cancelling copied something" >&2
	exit 1
fi

open_picker "$1"
rex send -s "$session" -b "$(overlay)" A
wait_for '[[ -z $(overlay) ]]'
wait_for "grep clipboard_written events.jsonl | grep -qF '$url'"
# Upper case also pastes into the source pane, whose tty echoes it.
wait_for "[[ \$(screen \$source | grep -cF '$url') -ge 2 ]]"
