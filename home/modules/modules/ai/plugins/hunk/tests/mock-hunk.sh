#!/usr/bin/env bash
set -eu
[[ $* == 'session list --json' ]]
jq -n --arg repo "$PWD/a repo" '{sessions: [{pid:122,repoRoot:$repo,sessionId:"stale"},{pid:123,repoRoot:$repo,sessionId:"ours"}]}'
