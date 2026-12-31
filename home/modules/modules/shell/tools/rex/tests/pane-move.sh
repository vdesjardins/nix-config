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
bracket() { rex "do" "$lua" --action "pane_consume_or_expel_$2" -s "$session" -b "$1"; }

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

count() {
	rex api call -s "$session" session.view |
		jq --arg window "$window" '.windows[] | select(.window_id == $window) | [.layers[].blocks[]] | length'
}

expect_count() {
	local got
	got=$(count)
	[[ $got == "$1" ]] || {
		echo "${2:-count}: expected $1 blocks, got $got" >&2
		exit 1
	}
}

focused_block() {
	rex api call -s "$session" session.view |
		jq -r --arg window "$window" '.windows[] | select(.window_id == $window) | .focused_block_id'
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

# Heights of specific blocks in percent, in argument order.
heights() {
	local view
	view=$(rex api call -s "$session" session.view)
	local out=()
	local id
	for id in "$@"; do
		out+=("$(jq -r --arg window "$window" --arg id "$id" '
			.windows[] | select(.window_id == $window)
			| [.layers[0].layout | .. | objects | select(.block_id == $id and .rect) | (.rect[3] * 100 | round | tostring)]
			| .[0]' <<<"$view")")
	done
	printf '%s\n' "${out[*]}"
}

expect_heights() {
	local want=$1
	shift
	local got
	got=$(heights "$@")
	[[ $got == "$want" ]] || {
		echo "heights: expected $want, got $got" >&2
		exit 1
	}
}

# --- 1. Whole-column horizontal moves and in-column vertical moves ---
columns
expect "H(A V(B C))"

# Edges are no-ops: no accidental column split or breakout.
move "$A" left
expect "H(A V(B C))" "leftmost column stays put"
move "$C" right
expect "H(A V(B C))" "rightmost column stays put"
move "$A" up
move "$A" down
expect "H(A V(B C))" "lone column ignores vertical moves"
move "$B" up
move "$C" down
expect "H(A V(B C))" "top/bottom of column ignores outward vertical moves"

# Moving left/right moves the WHOLE column, keeping focus on C.
rex api call -s "$session" session.focus_block "{\"block_id\":\"$C\"}" >/dev/null
move "$C" left
expect "H(V(B C) A)" "moving C left moves the whole column V(B C)"
expect_count 3 "no leftover placeholders after column move"
[[ $(focused_block) == "$C" ]] || {
	echo "focus left C after moving its column left" >&2
	exit 1
}

move "$B" right
expect "H(A V(B C))" "moving B right moves the whole column back"

# Moving up/down swaps panes within the column.
move "$C" up
expect "H(A V(C B))" "moving C up swaps within column"
move "$C" down
expect "H(A V(B C))" "moving C down swaps back within column"

# --- 2. Two multi-pane columns swapping preserves ratios and heights ---
window
C=$(rex split -s "$session" -b "$A" --split=right --ratio 60 --json -- sleep 600 | jq -r '.block_ids[0]')
B=$(rex split -s "$session" -b "$A" --split=below --ratio 70 --json -- sleep 600 | jq -r '.block_ids[0]')
D=$(rex split -s "$session" -b "$C" --split=below --ratio 40 --json -- sleep 600 | jq -r '.block_ids[0]')
expect "H(V(A B) V(C D))"
expect_widths "40 60"
expect_heights "30 70 60 40" "$A" "$B" "$C" "$D"

rex api call -s "$session" session.focus_block "{\"block_id\":\"$D\"}" >/dev/null
move "$D" left
expect "H(V(C D) V(A B))" "two stacked columns swap cleanly"
expect_widths "60 40" "columns carry their widths"
expect_heights "30 70 60 40" "$A" "$B" "$C" "$D"
expect_count 4 "no leftover placeholders after multi-pane swap"
[[ $(focused_block) == "$D" ]] || {
	echo "focus left D after multi-pane column swap" >&2
	exit 1
}

# Vertical move preserves uneven heights inside a column.
move "$B" up
expect "H(V(C D) V(B A))" "uneven stack swaps vertically"
expect_heights "70 30" "$B" "$A"
unset D

# --- 3. Three columns: widths preserved across column moves and consume/expel ---
# H(A H(V(B C) D)), columns 30, 42 and 28 wide.
three() {
	window
	B=$(rex split -s "$session" -b "$A" --split=right --ratio 70 --json -- sleep 600 | jq -r '.block_ids[0]')
	D=$(rex split -s "$session" -b "$B" --split=right --ratio 40 --json -- sleep 600 | jq -r '.block_ids[0]')
	C=$(split "$B" below)
}

three
expect "H(A H(V(B C) D))"
expect_widths "30 42 28"

# Move middle stacked column left and back.
move "$C" left
expect "H(H(V(B C) A) D)" "middle stacked column moves left"
expect_widths "42 30 28" "column widths travel with columns"
move "$C" right
expect "H(H(A V(B C)) D)" "stacked column moves right back"
expect_widths "30 42 28"

# Consume lone column A right into V(B C): freed width goes to receiving column.
rex api call -s "$session" session.focus_block "{\"block_id\":\"$A\"}" >/dev/null
bracket "$A" right
expect "H(V(V(B C) A) D)" "consume right stacks lone column A into V(B C)"
expect_widths "72 28" "receiving column absorbs freed width"
[[ $(focused_block) == "$A" ]] || {
	echo "focus left A after consume right" >&2
	exit 1
}

# Expel A back left into its own column.
bracket "$A" left
expect "H(H(A V(B C)) D)" "expel left puts A in its own column on the left"
expect_widths "36 36 28" "expel splits only its own column width, leaving D untouched"

# Consume lone column D left into V(B C).
three
bracket "$D" left
expect "H(A V(V(B C) D))" "consume left stacks lone column D into V(B C)"
expect_widths "30 70" "receiving column absorbs freed width from right"

# Expel D back right into its own column.
bracket "$D" right
expect "H(A H(V(B C) D))" "expel right puts D in its own column on the right"
expect_widths "30 35 35" "expel right splits only its own column width"
expect_count 4

# Consume with no neighbour on that side is a no-op.
three
bracket "$A" left
expect "H(A H(V(B C) D))" "consume left on leftmost lone column is a no-op"
bracket "$D" right
expect "H(A H(V(B C) D))" "consume right on rightmost lone column is a no-op"
unset D

# --- 4. Single-column stack expel and consume ---
unset B C
window
B=$(split "$A" below)
expect "V(A B)"

# Moving column left/right on a single column is a no-op.
move "$A" left
move "$A" right
expect "V(A B)" "single column cannot move left or right"

# Expel left turns stack into two columns; consume right stacks it back.
bracket "$A" left
expect "H(A B)" "expel left unstacks single column into H(A B)"
bracket "$A" right
expect "V(B A)" "consume right stacks A back into B"
bracket "$A" right
expect "H(B A)" "expel right unstacks single column into H(B A)"

# --- 5. Nested horizontal split inside a column ---
window
B=$(split "$A" right)
D=$(split "$B" below)
C=$(split "$B" right)
expect "H(A V(H(B C) D))"
move "$B" left
expect "H(V(H(B C) D) A)" "whole column including nested row moves left"
expect_count 4
unset D

# --- 6. Zoomed pane behavior ---
rex zoom -s "$session" "$A" --on >/dev/null
delegated "$A" right
bracket "$A" left
