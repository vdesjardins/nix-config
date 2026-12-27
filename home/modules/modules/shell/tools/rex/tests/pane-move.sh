# shellcheck shell=bash
# Usage: pane-move.sh PANE_MOVE_LUA
# Drives the actions on a real server. No client is attached, so a move that is
# left to the client fails in rex.client.queue.
set -euo pipefail

lua=$1
export REX_SERVER="unix://$XDG_RUNTIME_DIR/test.sock"
rex() { command rex --autostart=false "$@"; }

rex server run --listen "$REX_SERVER" --state-dir "$TMPDIR/state" >server.log 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true; cat server.log 2>/dev/null' EXIT
for _ in $(seq 100); do
	rex ls >/dev/null 2>&1 && break
	sleep 0.2
done

session=$(rex new moves --json -- sleep 600 | jq -r .session_id)

split() { rex split -s "$session" -b "$1" --split="$2" --json -- sleep 600 | jq -r '.block_ids[0]'; }

# A new window holding one pane, named A.
window() {
	local created
	created=$(rex window new -s "$session" --json -- sleep 600)
	window=$(jq -r .window_id <<<"$created")
	A=$(jq -r '.block_ids[0]' <<<"$created")
}

# H(A V(B C))
columns() {
	window
	B=$(split "$A" right)
	C=$(split "$B" below)
}

# The window's split tree, such as H(A V(B C)).
tree() {
	rex api call -s "$session" session.view | jq -r --arg window "$window" \
		--arg a "$A" --arg b "${B:-}" --arg c "${C:-}" '
		def tree: if .split
			then (if .split.direction == "horizontal" then "H" else "V" end)
				+ "(" + (.split.before | tree) + " " + (.split.after | tree) + ")"
			else {($a): "A", ($b): "B", ($c): "C"}[.block_id] // "?" end;
		.windows[] | select(.window_id == $window) | .layers[0].layout | tree'
}

move() { rex "do" "$lua" --action "pane_move_$2" -s "$session" -b "$1"; }

expect() {
	local got
	got=$(tree)
	[[ $got == "$1" ]] || {
		echo "${2:-layout}: expected $1, got $got" >&2
		exit 1
	}
}

delegated() {
	local output
	if output=$(move "$1" "$2" 2>&1); then
		echo "moving $2 was not left to the client" >&2
		exit 1
	fi
	grep -qF "pane.move.$2" <<<"$output" || {
		echo "$output" >&2
		exit 1
	}
}

columns
expect "H(A V(B C))"
delegated "$C" left
delegated "$C" up
delegated "$A" right
expect "H(A V(B C))" "a move the client makes"

move "$A" left
expect "H(A V(B C))" "a pane already filling its edge"

move "$C" right
expect "H(H(A B) C)" "a stacked pane moved to the right edge"

columns
move "$C" down
expect "V(H(A B) C)" "a stacked pane moved to the bottom edge"

columns
move "$B" up
expect "V(B H(A C))" "a stacked pane moved to the top edge"

# Placeholders must not outlive the move.
blocks=$(rex api call -s "$session" session.view |
	jq --arg window "$window" '.windows[] | select(.window_id == $window) | [.layers[].blocks[]] | length')
[[ $blocks == 3 ]] || {
	echo "expected 3 blocks after the move, got $blocks" >&2
	exit 1
}

unset B C
window
B=$(split "$A" below)
move "$A" left
expect "H(A B)" "a stack of two turned side by side"
move "$A" down
expect "V(B A)" "two columns turned into a stack"

rex zoom -s "$session" "$A" --on >/dev/null
delegated "$A" right
