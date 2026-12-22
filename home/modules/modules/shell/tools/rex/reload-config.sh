#!/usr/bin/env bash
# Reload the running Rex server's config after a Home Manager switch.
#
# Inputs (environment): REX_BIN, REX_CONFIG (file the server reads),
# CONFIG_ID (identity of the generated config, e.g. its store path),
# STATE_FILE (where the last reloaded identity is kept).
#
# Never starts, restarts or kills anything, and never fails the activation.

set -u

[ -x "${REX_BIN:-}" ] || exit 0

if [ -f "$STATE_FILE" ] && [ "$(cat -- "$STATE_FILE")" = "$CONFIG_ID" ]; then
	exit 0
fi

export REX_CONFIG
rex() { timeout --kill-after=2 15 "$REX_BIN" --autostart=false --timeout 5s "$@"; }

if ! check_output=$(rex config check 2>&1); then
	echo "rex: config check failed, keeping the running server's config:" >&2
	printf '%s\n' "$check_output" >&2
	exit 0
fi

reload_output=$(rex config reload 2>&1)
status=$?

case $status in
0)
	mkdir -p -- "$(dirname -- "$STATE_FILE")"
	printf '%s\n' "$CONFIG_ID" >"$STATE_FILE"
	echo "rex: reloaded the server config"
	;;
4)
	# No server is running; the next one reads the new config on start.
	;;
*)
	echo "rex: could not reload the server config (exit $status); run 'rex config reload' manually:" >&2
	printf '%s\n' "$reload_output" >&2
	;;
esac
exit 0
