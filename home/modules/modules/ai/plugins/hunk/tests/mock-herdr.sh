#!/usr/bin/env bash
set -eu
case $2 in
split)
	[[ $* == "pane split --current --direction right --cwd $PWD/a repo --focus --env HUNK_SPLIT_HANDSHAKE="* ]]
	state=${*: -1}
	printf '123\n' >"${state#HUNK_SPLIT_HANDSHAKE=}/pid"
	printf '{"result":{"pane":{"pane_id":"new"}}}\n'
	;;
run)
	expected='hunk-split --in-pane'
	if [[ ${EXPECTED_WATCH:-} == --no-watch ]]; then
		expected+=' --no-watch'
	fi
	[[ $# == 4 && $3 == new && $4 == "$expected $EXPECTED_VIEW" ]]
	cd 'a repo'
	read -ra command <<<"$4"
	bash -eu -o pipefail "$HUNK_SPLIT_SCRIPT" "${command[@]:1}"
	;;
*) exit 1 ;;
esac
