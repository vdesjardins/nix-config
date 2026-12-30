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

	long_body=$(printf 'Line %d: Grafana alert details to overflow the output height\n' {1..15})
	for i in {1..12}; do
		dunstify -a vesktop -u normal -t 500 "Grafana (#security-events) $i" "$long_body"
	done
	sleep 0.2
	[[ $(dunstctl count displayed) == 4 && $(dunstctl count waiting) == 8 ]]
	[[ $(niri msg layers | grep -c 'Namespace: "notifications"') == 1 ]]

	for _ in {1..80}; do
		[[ $(dunstctl count displayed) == 0 && $(dunstctl count waiting) == 0 ]] && break
		sleep 0.1
	done
	sleep 0.2
	[[ $(dunstctl count displayed) == 0 && $(dunstctl count waiting) == 0 ]]
	[[ $(dunstctl count history) == 12 ]]
	[[ $(niri msg layers | grep -c 'Namespace: "notifications"' || true) == 0 ]]

	# Verify a subsequent sticky notification maps and tears down on close-all.
	dunstify -a vesktop -u normal -t 0 "Sticky after burst" "$long_body"
	sleep 0.2
	[[ $(niri msg layers | grep -c 'Namespace: "notifications"') == 1 ]]
	dunstctl close-all
	sleep 0.2
	[[ $(dunstctl count displayed) == 0 && $(dunstctl count waiting) == 0 ]]
	[[ $(niri msg layers | grep -c 'Namespace: "notifications"' || true) == 0 ]]

	if grep -E 'Legacy height|legacy offset' "$3"; then
		echo "Unexpected Dunst legacy config warning" >&2
		exit 1
	fi
	exit
fi

work=$(mktemp -d)
sway_pid=
niri_pid=
cleanup() {
	if [[ -n $niri_pid ]]; then
		kill "$niri_pid" 2>/dev/null || true
		wait "$niri_pid" || true
	fi
	if [[ -n $sway_pid ]]; then
		kill "$sway_pid" 2>/dev/null || true
		wait "$sway_pid" || true
	fi
	rm -rf "$work"
}
trap cleanup EXIT

export XDG_DATA_DIRS="$work" XDG_DATA_HOME="$work" XDG_CONFIG_HOME="$work"
export XDG_RUNTIME_DIR="$work/run"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
unset DISPLAY

export WLR_BACKENDS=headless
export WLR_RENDERER=pixman
export WLR_LIBINPUT_NO_DEVICES=1
export SWAYSOCK="$XDG_RUNTIME_DIR/sway.sock"

cat >"$work/sway.conf" <<'EOF'
output HEADLESS-1 resolution 1280x720
EOF

sway -c "$work/sway.conf" >"$work/sway.log" 2>&1 &
sway_pid=$!
for _ in {1..100}; do
	[[ -S "$XDG_RUNTIME_DIR/wayland-1" ]] && break
	sleep 0.05
done
if [[ ! -S "$XDG_RUNTIME_DIR/wayland-1" ]]; then
	cat "$work/sway.log" >&2
	exit 1
fi

export WAYLAND_DISPLAY=wayland-1
: >"$work/niri.kdl"
LIBGL_ALWAYS_SOFTWARE=1 WINIT_UNIX_BACKEND=wayland niri -c "$work/niri.kdl" >"$work/niri.log" 2>&1 &
niri_pid=$!
for _ in {1..100}; do
	[[ -S "$XDG_RUNTIME_DIR/wayland-2" ]] && break
	sleep 0.05
done
if [[ ! -S "$XDG_RUNTIME_DIR/wayland-2" ]]; then
	cat "$work/niri.log" >&2
	exit 1
fi

export WAYLAND_DISPLAY=wayland-2
niri_socks=("$XDG_RUNTIME_DIR"/niri.wayland-2.*.sock)
export NIRI_SOCKET="${niri_socks[0]}"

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
