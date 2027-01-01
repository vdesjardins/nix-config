#!/usr/bin/env bash
# Clicks bar items under Niri nested in a headless Sway; only Niri moves keyboard
# focus the way that used to swallow clicks. Every click lands on pill padding.
# Usage: bell-click.sh <shell-dir> <virtual_pointer.py>   (needs TMPDIR)
set -euo pipefail

if [[ $1 == --session ]]; then
	quickshell -p "$2" >"$TMPDIR/qs.log" 2>&1 &
	qs_pid=$!
	mkfifo "$TMPDIR/pointer"
	# The pointer enters through the outer compositor.
	WAYLAND_DISPLAY=wayland-1 python3 "$3" 1280 720 <"$TMPDIR/pointer" &
	pointer_pid=$!
	exec 9>"$TMPDIR/pointer"
	trap 'exec 9>&-; kill "$qs_pid" "$pointer_pid" 2>/dev/null || true; wait' EXIT

	state() {
		if niri msg --json layers | grep -q quickshell-notification-center; then echo open; else echo closed; fi
	}
	fail() {
		echo "FAIL: $*" >&2
		cat "$TMPDIR/qs.log" >&2
		exit 1
	}
	for _ in {1..100}; do
		niri msg --json layers | grep -q '"quickshell"' && break
		sleep 0.1
	done
	sleep 1

	popover() { quickshell ipc --pid "$qs_pid" call shell status | grep '^{' | jq -r .activePopover; }
	click() {
		echo "move $1 $2" >&9
		sleep 0.3
		echo click >&9
		sleep 0.7
	}
	# Bell at the right end of the bottom bar, clock at the left end.
	bell=(1265 680)
	clock=(15 680)

	for want in open closed open closed open closed; do
		click "${bell[@]}"
		[[ $(state) == "$want" ]] || fail "expected the center to be $want"
	done

	for want in clock "" clock ""; do
		click "${clock[@]}"
		[[ $(popover) == "$want" ]] || fail "expected popover '$want', got '$(popover)'"
	done

	# The open center holds keyboard focus; the next item must still take one click.
	click "${bell[@]}"
	[[ $(state) == open ]] || fail "expected the center to be open"
	click "${clock[@]}"
	[[ $(popover) == clock ]] || fail "first click on the clock was lost"
	click "${clock[@]}"

	expect() {
		sleep 0.5
		[[ $(state) == "$1" ]] || fail "$2: expected the center to be $1"
	}
	open_center() {
		quickshell ipc --pid "$qs_pid" call notifications toggleCenter >/dev/null
		expect open "toggleCenter"
	}
	# Empty output, clear of both the center and the bar.
	outside=(300 150)
	# The bottom padding of the center.
	inside=(900 652)

	card_body=(1050 600)
	card_action=(936 623)
	card_dismiss=(1240 584)

	# Opened without a click, as the keybinding does.
	open_center
	click "${inside[@]}"
	expect open "click inside"
	click "${outside[@]}"
	expect closed "outside click"

	open_center
	click 640 695
	expect closed "click on the empty bar"

	click "${bell[@]}"
	expect open "bell click"
	wtype -k Escape
	expect closed "Escape"

	foot sleep 60 >"$TMPDIR/foot.log" 2>&1 &
	for _ in {1..100}; do
		niri msg --json windows | grep -q foot && break
		sleep 0.1
	done
	sleep 1
	open_center
	click 100 100
	expect closed "click on a window"

	# A card with an action, then its dismiss button.
	quickshell ipc --pid "$qs_pid" call notifications dnd on >/dev/null
	notify-send --wait --expire-time=0 --action=ok=Confirm Summary >"$TMPDIR/action" &
	sleep 1
	open_center
	click "${card_body[@]}"
	expect open "click on a card"
	click "${card_action[@]}"
	expect open "click on an action"
	[[ $(<"$TMPDIR/action") == ok ]] || fail "the action was not invoked"

	# With an action too, so that the card has the same layout.
	notify-send --expire-time=0 --action=ok=Confirm Second >/dev/null &
	sleep 0.5
	click "${card_dismiss[@]}"
	expect open "click on a dismiss button"
	[[ $(quickshell ipc --pid "$qs_pid" call notifications count) == "0 0" ]] || fail "the card was not dismissed"
	exit
fi

shell_dir=$1
pointer=$2
export XDG_RUNTIME_DIR=$TMPDIR/run XDG_CONFIG_HOME=$TMPDIR/config XDG_STATE_HOME=$TMPDIR/state
export XDG_CACHE_HOME=$TMPDIR/cache XDG_DATA_HOME=$TMPDIR/data
mkdir -m 700 "$XDG_RUNTIME_DIR"
cp -rL "$shell_dir" "$TMPDIR/shell"
chmod -R u+w "$TMPDIR/shell"
jq '.widgets |= map(select(.id == "notifications" or .id == "clock") | if .id == "clock" then .section = "left" else . end)' "$shell_dir/manifest.json" >"$TMPDIR/manifest.json"
export QUICKSHELL_MANIFEST_PATH=$TMPDIR/manifest.json QUICKSHELL_THEME_PATH=$shell_dir/theme.json

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true; wait' EXIT
wait_for() {
	for _ in {1..100}; do
		[[ -S $XDG_RUNTIME_DIR/$1 ]] && return
		sleep 0.1
	done
	cat "$TMPDIR"/{sway,niri}.log >&2 || true
	exit 1
}

printf 'output HEADLESS-1 resolution 1280x720\ndefault_border none\n' >"$TMPDIR/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
	sway -c "$TMPDIR/sway.conf" >"$TMPDIR/sway.log" 2>&1 &
pids+=($!)
wait_for wayland-1

echo 'hotkey-overlay { skip-at-startup; }' >"$TMPDIR/niri.kdl"
WAYLAND_DISPLAY=wayland-1 LIBGL_ALWAYS_SOFTWARE=1 WINIT_UNIX_BACKEND=wayland \
	niri -c "$TMPDIR/niri.kdl" >"$TMPDIR/niri.log" 2>&1 &
pids+=($!)
wait_for wayland-2

socks=("$XDG_RUNTIME_DIR"/niri.wayland-2.*.sock)
export NIRI_SOCKET=${socks[0]} WAYLAND_DISPLAY=wayland-2 XDG_CURRENT_DESKTOP=niri
export QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software

# No service activation: nothing else may start inside the fixture.
cat >"$TMPDIR/bus.conf" <<'BUS'
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <policy context="default">
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
BUS
dbus-run-session --config-file="$TMPDIR/bus.conf" -- bash "$0" --session "$TMPDIR/shell" "$pointer"
