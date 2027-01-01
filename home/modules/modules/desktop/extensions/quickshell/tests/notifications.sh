#!/usr/bin/env bash
# Drives notifications and OSDs in a headless Sway session on a private D-Bus bus.
# Usage: notifications.sh <shell-dir> <layer_surfaces.py>   (needs XDG_RUNTIME_DIR and XDG_CONFIG_HOME)
set -euo pipefail

shell_dir=$1
parser=$2
trace=$TMPDIR/wayland.trace
log=$TMPDIR/notifications.log
: >"$log"

# Install as the "default" config so that unqualified `ipc call` is exercised.
config=$XDG_CONFIG_HOME/quickshell/default
mkdir -p "$config"
cp -rL "$shell_dir/." "$config/"
chmod -R u+w "$config"
# Without the backlight widget nothing polls, so only udev events can update the OSD.
jq 'del(.widgets[] | select(.id == "backlight"))' "$shell_dir/manifest.json" >"$TMPDIR/manifest.json"
export QUICKSHELL_MANIFEST_PATH=$TMPDIR/manifest.json
export QUICKSHELL_THEME_PATH=$shell_dir/theme.json

cat >"$TMPDIR/busctl" <<MOCK
#!$BASH
if [[ "\$*" == *GetConnectionUnixProcessID* && ! -e "$TMPDIR/busctl-failed" ]]; then
	touch "$TMPDIR/busctl-failed"
	exit 1
fi
exec $(command -v busctl) "\$@"
MOCK
chmod +x "$TMPDIR/busctl"
export QUICKSHELL_BUSCTL_BIN=$TMPDIR/busctl

# Slow brightness reader and hand-fed udev monitor.
export MOCK_LEVEL=$TMPDIR/level MOCK_EVENTS=$TMPDIR/events
echo 30 >"$MOCK_LEVEL"
: >"$MOCK_EVENTS"
cat >"$TMPDIR/brightnessctl" <<MOCK
#!$BASH
level=\$(cat "$MOCK_LEVEL")
echo "\$level" >>"$TMPDIR/reads"
sleep 0.6
echo "mock,backlight,\$level,\$level%,100"
MOCK
cat >"$TMPDIR/udevadm" <<MOCK
#!$BASH
exec tail -n 0 -F "$MOCK_EVENTS"
MOCK
chmod +x "$TMPDIR/brightnessctl" "$TMPDIR/udevadm"
export QUICKSHELL_BRIGHTNESSCTL_BIN=$TMPDIR/brightnessctl
export QUICKSHELL_UDEVADM_BIN=$TMPDIR/udevadm

pids=()
cleanup() {
	for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
	wait 2>/dev/null || true
}
trap cleanup EXIT

fail() {
	echo "FAIL: $*" >&2
	cat "$log" >&2
	exit 1
}

# Retry a command until it succeeds.
eventually() {
	for _ in $(seq 1 60); do
		"$@" && return 0
		sleep 0.1
	done
	return 1
}

printf 'output HEADLESS-1 resolution 1280x800\n' >"$TMPDIR/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
	sway -c "$TMPDIR/sway.conf" >"$TMPDIR/sway.log" 2>&1 &
pids+=($!)
sockets() {
	SWAYSOCK=$(find "$XDG_RUNTIME_DIR" -name 'sway-ipc.*.sock')
	WAYLAND_DISPLAY=$(find "$XDG_RUNTIME_DIR" -name 'wayland-[0-9]' -printf '%f\n' | head -n 1)
	[[ -n $SWAYSOCK && -n $WAYLAND_DISPLAY ]]
}
eventually sockets || fail "sway did not start: $(cat "$TMPDIR/sway.log")"
export SWAYSOCK WAYLAND_DISPLAY QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software

WAYLAND_DEBUG=client quickshell >"$log" 2>"$trace" &
qs_pid=$!
pids+=("$qs_pid")

ipc() {
	quickshell ipc call "$@" 2>>"$log" | tail -n 1
}

answers() {
	local want=$1
	shift
	[[ $(ipc "$@") == "$want" ]]
}

expect() {
	eventually answers "$@" || fail "$2 ${*:3}: expected '$1', got '$(ipc "${@:2}")'"
}

# Run a mutating call one time.
call_is() {
	local want=$1 got
	shift
	got=$(ipc "$@")
	[[ $got == "$want" ]] || fail "$2 ${*:3}: expected '$want', got '$got'"
}

# A field of the newest entry, or of the entry with a given summary.
field() { ipc notifications dump | jq -r ".[0].$1"; }
entry() { ipc notifications dump | jq -r --arg s "$1" '.[] | select(.summary == $s) | .'"$2"; }
is() {
	local want=$1
	shift
	[[ $("$@") == "$want" ]]
}

closed_signal() { grep -q "NotificationClosed (uint32 $1, uint32 $2)" "$TMPDIR/signals"; }

# Notify with actions, which notify-send can only send while blocking.
notify_action() {
	gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
		--method org.freedesktop.Notifications.Notify tester "$1" "" "Action" "" "['do', '$2']" "{}" "$3" |
		grep -oE '[0-9]+' | tail -n 1
}

# count is "<queued toasts> <history entries>".
count() { expect "$1" notifications count; }

status() { ipc shell status | jq -r ".$1"; }

# "<output> <layer> <width> <height> <exclusive-zone>" for each surface of a namespace.
surfaces() { python3 "$parser" "$trace" "$1"; }

has_surface() { [[ $(surfaces "$1") == "$2 "* ]]; }
no_surface() { [[ -z $(surfaces "$1") ]]; }

reset() {
	ipc notifications clear >/dev/null
	ipc notifications dismissAll >/dev/null
	count "0 0"
}

eventually grep -q "Configuration Loaded" "$log" || fail "shell did not load"
gdbus monitor --session --dest org.freedesktop.Notifications >"$TMPDIR/signals" &
pids+=($!)
expect "off" notifications dnd status
count "0 0"
[[ -e $TMPDIR/busctl-failed ]] || fail "the failing ownership query was not exercised"

# The ownership monitor is restarted when it stops.
monitors() {
	local f
	for f in /proc/[0-9]*/cmdline; do
		tr '\0' ' ' <"$f" 2>/dev/null | grep -q "^[^ ]*gdbus monitor .*--dest org.freedesktop.Notifications" &&
			awk '{ print $4 }' "${f%cmdline}stat" | grep -qx "$qs_pid" && basename "${f%/cmdline}"
	done
	return 0
}
first=$(monitors)
[[ -n $first ]] || fail "no ownership monitor"
kill "$first"
restarted() { [[ -n $(monitors) && $(monitors) != "$first" ]]; }
eventually restarted || fail "monitor was not restarted"
expect "off" notifications dnd status

# Another instance must not claim to control notifications it does not receive.
cp -r "$config" "$TMPDIR/second"
quickshell -p "$TMPDIR/second" >"$TMPDIR/second.log" 2>&1 &
second_pid=$!
pids+=("$second_pid")
eventually grep -q "Configuration Loaded" "$TMPDIR/second.log" || fail "second shell did not load"
sleep 1
got=$(quickshell ipc --pid "$second_pid" call notifications dnd on | tail -n 1)
[[ $got == unavailable ]] || fail "non-owner reported DND '$got'"
kill "$second_pid"

# Toasts and the center are overlays; the center pushes nothing aside.
id=$(notify-send -p -t 0 "Sticky" "body")
count "1 1"
eventually has_surface quickshell-toasts "HEADLESS-1 overlay" || fail "toasts: $(surfaces quickshell-toasts)"
ipc notifications toggleCenter >/dev/null
eventually has_surface quickshell-notification-center "HEADLESS-1 overlay" || fail "center: $(surfaces quickshell-notification-center)"
read -r _ _ _ _ zone < <(surfaces quickshell-notification-center)
[[ $zone == 0 ]] || fail "center reserves $zone px"

# The center is as tall as its content, up to a third of the 800px output.
center_height() { surfaces quickshell-notification-center | awk '{ print $4 }'; }
fitted() {
	local h
	h=$(center_height)
	((h > 60 && h < 267))
}
eventually fitted || fail "center with one notification is $(center_height) px"
for i in $(seq 1 12); do notify-send -t 0 "Filler $i" "body" >/dev/null; done
eventually is 267 center_height || fail "full center is $(center_height) px"
ipc notifications clear >/dev/null
eventually fitted || fail "emptied center is $(center_height) px"
ipc notifications toggleCenter >/dev/null

# Closing a toast tells the sender; the recalled copy stays until dismissed.
reset
notify-send -w -t 0 "Waiting" "body" &
waiter=$!
count "1 1"
ipc notifications dismissAll >/dev/null
eventually bash -c "! kill -0 $waiter 2>/dev/null" || fail "sender was not told about the dismissal"
count "0 1"
reset
notify-send -t 300 "Timed" "body"
count "0 1"
ipc notifications recall >/dev/null
sleep 1
count "1 1"

# A sender that retracts its notification removes it.
reset
id=$(notify-send -p -t 0 "Retracted")
count "1 1"
gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
	--method org.freedesktop.Notifications.CloseNotification "$id" >/dev/null
count "0 0"

# A progress-only replacement restarts the timer and brings the toast back.
progress() { ipc notifications dump | jq -r '.[0].progress'; }
id=$(notify-send -p -t 3000 -h int:value:10 "Copy" "files")
sleep 2
notify-send -r "$id" -t 3000 -h int:value:50 "Copy" "files"
sleep 2
count "1 1"
[[ $(progress) == 0.5 ]] || fail "progress not updated: $(progress)"
count "0 1"
notify-send -r "$id" -t 3000 -h int:value:70 "Copy" "files"
count "1 1"

# Transient toasts expire even when hidden behind a full stack.
reset
passing=$(notify-send -p -e -t 1500 "Alone")
count "1 0"
eventually closed_signal "$passing" 1 || fail "transient did not expire"
count "0 0"
passing=$(notify-send -p -e -t 300 "Transient" "body")
for i in 1 2 3 4 5; do notify-send -t 0 "Sticky $i"; done
count "5 5"
eventually closed_signal "$passing" 1 || fail "hidden transient did not expire"

# Only five toasts are on screen, however many are queued.
reset
notify-send -t 0 "Burst 1"
eventually has_surface quickshell-toasts HEADLESS-1 || fail "no toast surface"
sleep 0.5
read -r _ _ _ one _ < <(surfaces quickshell-toasts)
for i in $(seq 2 8); do notify-send -t 0 "Burst $i"; done
count "8 8"
sleep 0.5
read -r _ _ _ many _ < <(surfaces quickshell-toasts)
((many > 4 * one && many < 6 * one)) || fail "stack height $many for card height $one"

# Do Not Disturb keeps toasts off screen without closing them.
reset
call_is "on" notifications dnd on
notify-send -t 0 "Quiet" "body"
count "0 1"
[[ $(ipc notifications dump | jq -r '.[0].closed') == false ]] || fail "DND closed the notification"
eventually no_surface quickshell-toasts || fail "toast surface under DND"
# Neither a replacement nor a recalled toast may show new text under DND.
ipc notifications recall >/dev/null
count "1 1"
id=$(notify-send -p -t 0 "Held" "old")
ipc notifications recall >/dev/null
count "2 2"
notify-send -r "$id" -t 0 "Held" "secret"
count "1 2"
is false entry Held queued || fail "replacement shown under DND"
# A replacement that turns transient leaves nothing behind.
notify-send -r "$id" -e -t 100 "Held" "gone"
eventually closed_signal "$id" 1 || fail "transient replacement under DND was not expired"
count "1 1"
call_is "off" notifications dnd toggle

# A replacement moves to the front of the stack and of the history.
reset
id=$(notify-send -p -t 0 "Oldest")
for i in 1 2 3 4 5; do notify-send -t 0 "Newer $i"; done
count "6 6"
is false entry Oldest shown || fail "sixth toast counted as shown"
notify-send -r "$id" -t 0 "Oldest" "updated"
eventually is true entry Oldest shown || fail "replacement stayed hidden"
is Oldest field summary || fail "replacement not promoted: $(field summary)"
eventually is 0 entry Oldest top || fail "replacement not on top: $(entry Oldest top)"

# A renamed action is a replacement too.
reset
id=$(notify_action 0 open 500)
count "0 1"
notify_action "$id" updated 500 >/dev/null
count "1 1"

# The history limit holds after replacements, and spares the one just updated.
reset
id=$(notify-send -p -t 0 "First")
passing=$(notify-send -p -e -t 0 "Becomes ordinary")
for i in $(seq 1 49); do notify-send -t 0 "Fill $i"; done
count "51 50"
notify-send -r "$id" -t 0 "First" "updated"
notify-send -r "$passing" -t 0 "Becomes ordinary" "now"
eventually is 50 bash -c "quickshell ipc call notifications count 2>/dev/null | tail -n 1 | cut -d' ' -f2" ||
	fail "history over limit: $(ipc notifications count)"
is true entry First queued || fail "updated notification was evicted"

# Tall cards are cut off at the bottom, never the newest one.
reset
body=$'one\ntwo\nthree\nfour\nfive'
for i in 1 2 3 4 5; do
	gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
		--method org.freedesktop.Notifications.Notify tester 0 "" "Tall $i" "$body$body" \
		"['a','A long button label number one','b','A long button label number two','c','A long button label number three','d','A long button label number four','e','A long button label number five','f','A long button label number six']" \
		"{}" 0 >/dev/null
done
count "5 5"
eventually is 0 entry "Tall 5" top || fail "newest toast not on top"
is true entry "Tall 5" shown || fail "newest toast not shown"
is false entry "Tall 1" shown || fail "clipped toast counted as shown"
read -r _ _ _ height _ < <(surfaces quickshell-toasts)
((height <= 800 - 52 - 20)) || fail "toasts taller than the output: $height"

# A transient arriving while the center is open is shown in it.
reset
ipc notifications toggleCenter >/dev/null
notify-send -e -t 3000 "Drawer"
eventually is true entry Drawer inDrawer || fail "transient not shown in the center"
ipc notifications toggleCenter >/dev/null

# A hot reload keeps open notifications recallable and closes transients.
reset
notify-send -t 0 "Survivor"
notify-send -e -t 60000 "Passing"
count "2 1"
echo "// reload" >>"$config/shell.qml"
eventually bash -c "(( \$(grep -c 'Configuration Loaded' '$log') > 1 ))" || fail "no reload"
expect "off" notifications dnd status
count "0 1"
ipc notifications recall >/dev/null
count "1 1"

# Brightness changes during a slow read are not lost.
reset
sleep 1.5
change() {
	echo "$1" >"$MOCK_LEVEL"
	echo "UDEV [1] change /devices/backlight (backlight)" >>"$MOCK_EVENTS"
}
change 35
eventually grep -qx 35 "$TMPDIR/reads" || fail "first change was not read"
change 40
settled() { [[ $(status osdLabel) == "40%" ]]; }
eventually settled || fail "stale brightness: $(status osdLabel)"
eventually has_surface quickshell-osd "HEADLESS-1 overlay" || fail "osd: $(surfaces quickshell-osd)"

ipc osd display x "Test" -1 >/dev/null
[[ $(status osdVisible) == true ]] || fail "OSD did not show"
sleep 2
[[ $(status osdVisible) == false ]] || fail "OSD did not hide"

# An unplugged OSD output does not leave the OSD invisible.
swaymsg create_output >/dev/null
ipc osd display x "Here" -1 >/dev/null
eventually has_surface quickshell-osd HEADLESS-1 || fail "no osd"
swaymsg output HEADLESS-1 unplug >/dev/null
sleep 0.3
ipc osd display x "There" -1 >/dev/null
eventually has_surface quickshell-osd HEADLESS-2 || fail "osd stayed on a vanished output: $(surfaces quickshell-osd)"

# Unplugging the output moves toasts and closes the center.
swaymsg create_output >/dev/null
notify-send -t 0 "Before unplug"
eventually has_surface quickshell-toasts HEADLESS-2 || fail "no toast surface"
swaymsg output HEADLESS-2 unplug >/dev/null
eventually has_surface quickshell-toasts HEADLESS-3 || fail "toasts lost with their output: $(surfaces quickshell-toasts)"
swaymsg create_output >/dev/null
ipc notifications toggleCenter >/dev/null
eventually has_surface quickshell-notification-center HEADLESS-3 || fail "center not on HEADLESS-3"
swaymsg output HEADLESS-3 unplug >/dev/null
eventually has_surface quickshell-toasts HEADLESS-4 || fail "toasts suppressed by a vanished center"

if grep -E "TypeError|ReferenceError|Unable to assign|Binding loop|is not a function|Cannot read property" "$log"; then
	fail "QML runtime errors"
fi
