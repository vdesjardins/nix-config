# shellcheck shell=bash
# Opens a URL in a Rex split beside the calling pane. A non-zero exit tells the
# caller to use its own default browser.
[ -n "${REX_BLOCK:-}" ] || exit 1
exec rex split -b "$REX_BLOCK" -- "$TERMINAL_BROWSER" open "$1"
