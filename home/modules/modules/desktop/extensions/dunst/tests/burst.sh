#!/usr/bin/env bash
set -euo pipefail

if [[ $1 == --session ]]; then
	dunst -config "$2" >"$3" 2>&1 &
	dunst_pid=$!
	trap 'kill "$dunst_pid" 2>/dev/null || true; wait "$dunst_pid" || true' EXIT
	for _ in {1..100}; do
		kill -0 "$dunst_pid"
		owner=$(dbus-send --session --print-reply --dest=org.freedesktop.DBus \
			/org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner \
			string:org.freedesktop.Notifications)
		[[ $owner == *'boolean true'* ]] && break
		sleep 0.05
	done
	[[ $owner == *'boolean true'* ]]

	# No input has reached the virtual display since it started.
	sleep 2
	for i in {1..10}; do
		dunstify -a vesktop -u normal -t 500 "Grafana test" "Alert $i"
	done
	displayed=$(dunstctl count displayed)
	waiting=$(dunstctl count waiting)
	[[ $displayed == 4 && $waiting == 6 ]]
	for _ in {1..60}; do
		[[ $(dunstctl count displayed) == 0 && $(dunstctl count waiting) == 0 ]] && break
		sleep 0.1
	done
	displayed=$(dunstctl count displayed)
	waiting=$(dunstctl count waiting)
	history=$(dunstctl count history)
	printf 'After idle burst: displayed=%s waiting=%s history=%s\n' "$displayed" "$waiting" "$history"
	[[ $displayed == 0 && $waiting == 0 && $history == 10 ]]
	if grep -E 'Legacy height|legacy offset' "$3"; then
		echo "Unexpected Dunst legacy config warning" >&2
		exit 1
	fi

	dunstctl history-pop
	[[ $(dunstctl count displayed) == 1 ]]
	dunstify -a vesktop -u normal -t 0 "Sticky test"
	[[ $(dunstctl count displayed) == 2 ]]
	dunstctl close-all
	[[ $(dunstctl count displayed) == 0 && $(dunstctl count waiting) == 0 ]]
	exit
fi

work=$(mktemp -d)
xvfb_pid=
cleanup() {
	if [[ -n $xvfb_pid ]]; then
		kill "$xvfb_pid" 2>/dev/null || true
		wait "$xvfb_pid" || true
	fi
	rm -rf "$work"
}
trap cleanup EXIT
export XDG_DATA_DIRS="$work" XDG_DATA_HOME="$work" XDG_RUNTIME_DIR="$work"
unset WAYLAND_DISPLAY

Xvfb -noreset -displayfd 3 -nolisten tcp -screen 0 1280x720x24 3>"$work/display" >"$work/xvfb.log" 2>&1 &
xvfb_pid=$!
for _ in {1..100}; do
	[[ -s $work/display ]] && break
	sleep 0.05
done
if [[ ! -s $work/display ]]; then
	grep . "$work/xvfb.log" >&2
	exit 1
fi
DISPLAY=":$(<"$work/display")"
export DISPLAY

cat >"$work/bus.conf" <<'EOF'
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <policy context="default">
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
EOF

if ! dbus-run-session --config-file="$work/bus.conf" -- bash "$0" --session "$1" "$work/dunst.log"; then
	if [[ -f $work/dunst.log ]]; then grep -E 'WARNING|ERROR|CRITICAL' "$work/dunst.log" >&2 || true; fi
	exit 1
fi
