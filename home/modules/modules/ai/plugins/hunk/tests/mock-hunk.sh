#!/usr/bin/env bash
set -eu
if [[ $1 == diff ]]; then
	[[ $PWD == */'a repo' ]]
	if [[ $EXPECTED_VIEW == --staged ]]; then
		[[ $# == 2 && $2 == --staged ]]
	else
		[[ $# == 1 ]]
	fi
	exit
fi
[[ $* == 'session list --json' ]]
jq -n --arg repo "$PWD/a repo" '{sessions: [{pid:122,repoRoot:$repo,sessionId:"stale"},{pid:123,repoRoot:$repo,sessionId:"ours"}]}'
