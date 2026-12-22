#!/usr/bin/env bash
set -eu
case $2 in
split)
	[[ $* == "pane split --current --direction right --cwd $PWD/a repo --focus --env HUNK_SPLIT_HANDSHAKE="* ]]
	state=${*: -1}
	printf '123\n' >"${state#HUNK_SPLIT_HANDSHAKE=}/pid"
	printf '{"result":{"pane":{"pane_id":"new"}}}\n'
	;;
run) [[ $* == 'pane run new hunk-split --in-pane' ]] ;;
*) exit 1 ;;
esac
