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
		--arg a "$A" --arg b "${B:-}" --arg c "${C:-}" --arg d "${D:-}" --arg e "${E:-}" '
		def tree: if .split
			then (if .split.direction == "horizontal" then "H" else "V" end)
				+ "(" + (.split.before | tree) + " " + (.split.after | tree) + ")"
			else {($a): "A", ($b): "B", ($c): "C", ($d): "D", ($e): "E"}[.block_id] // "?" end;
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
delegated "$C" up
delegated "$B" down
expect "H(A V(B C))" "a move inside a column"

move "$A" left
expect "H(A V(B C))" "a pane already filling its edge"

move "$C" left
expect "H(V(A C) B)" "a pane moved into the column on its left"

columns
move "$A" right
expect "V(V(B A) C)" "a lone pane merged between the two panes on its right"

columns
move "$C" right
expect "H(H(A B) C)" "a stacked pane moved to the right edge"

columns
move "$C" down
expect "V(H(A B) C)" "a stacked pane moved to the bottom edge"

columns
move "$B" up
expect "V(B H(A C))" "a stacked pane moved to the top edge"

# Placeholders must not outlive the move.
count() {
	rex api call -s "$session" session.view |
		jq --arg window "$window" '.windows[] | select(.window_id == $window) | [.layers[].blocks[]] | length'
}
[[ $(count) == 3 ]] || {
	echo "expected 3 blocks after the move, got $(count)" >&2
	exit 1
}

# H(A H(V(B C) D)), columns 30, 42 and 28 wide.
three() {
	window
	B=$(rex split -s "$session" -b "$A" --split=right --ratio 70 --json -- sleep 600 | jq -r '.block_ids[0]')
	D=$(rex split -s "$session" -b "$B" --split=right --ratio 40 --json -- sleep 600 | jq -r '.block_ids[0]')
	C=$(split "$B" below)
}

# The widths of the columns, in percent.
widths() {
	rex api call -s "$session" session.view | jq -r --arg window "$window" '
		.windows[] | select(.window_id == $window)
		| [.layers[0].layout | .. | objects | select(.block_id and .rect) | .rect | {x: .[0], w: .[2]}]
		| unique_by(.x) | map(.w * 100 | round | tostring) | join(" ")'
}

expect_widths() {
	[[ $(widths) == "$1" ]] || {
		echo "${2:-widths}: expected $1, got $(widths)" >&2
		exit 1
	}
}

three
expect "H(A H(V(B C) D))"
expect_widths "30 42 28"

rex api call -s "$session" session.focus_block "{\"block_id\":\"$A\"}" >/dev/null
move "$A" right
expect "H(V(V(B A) C) D)" "a lone column merged into the next one"
expect_widths "72 28" "the receiving column takes the freed width"
focused=$(rex api call -s "$session" session.view |
	jq -r --arg window "$window" '.windows[] | select(.window_id == $window) | .focused_block_id')
[[ $focused == "$A" ]] || {
	echo "focus left the moved pane" >&2
	exit 1
}

move "$A" right
expect "H(V(B C) V(A D))" "a pane moved on to the last column"
expect_widths "72 28" "columns that stay keep their width"

move "$A" left
expect "H(V(V(A B) C) D)" "a pane moved back beside the pane level with it"

three
move "$D" left
expect "H(A V(V(B D) C))" "a full-height pane lands level with its centre"
expect_widths "30 70"

# A group inside a column is one place in it: H(A V(H(B C) D)).
window
B=$(split "$A" right)
D=$(split "$B" below)
C=$(split "$B" right)
expect "H(A V(H(B C) D))"
delegated "$B" right
move "$A" right
expect "V(V(H(B C) A) D)" "a lone pane beside a row inside the column"

window
B=$(split "$A" right)
C=$(split "$A" below)
D=$(split "$B" below)
E=$(split "$D" right)
expect "H(V(A C) V(B H(D E)))"
move "$C" right
expect "H(A V(B V(C H(D E))))" "a pane inserted beside a row, not into it"
[[ $(count) == 5 ]] || {
	echo "expected 5 blocks after the move, got $(count)" >&2
	exit 1
}
unset D E

# Rows, when the root splits into them: V(H(A B) C).
window
C=$(split "$A" below)
B=$(split "$A" right)
expect "V(H(A B) C)"
move "$C" up
expect "H(H(A C) B)" "a lone row merged between the panes above it"

# Columns above a full-width pane are still columns.
window
C=$(split "$A" below)
B=$(split "$A" right)
move "$A" right
expect "V(V(A B) C)" "columns above a full-width pane"

window
C=$(split "$A" below)
B=$(split "$A" right)
move "$A" down
expect "V(B H(A C))" "a pane moved into the row below"

unset B C
window
B=$(split "$A" below)
move "$A" left
expect "H(A B)" "a stack of two turned side by side"
move "$A" down
expect "V(B A)" "two columns turned into a stack"
move "$A" up
expect "H(A B)" "two rows turned side by side"

rex zoom -s "$session" "$A" --on >/dev/null
delegated "$A" right
