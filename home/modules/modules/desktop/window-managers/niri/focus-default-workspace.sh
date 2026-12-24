#!/usr/bin/env bash
# Show a named workspace on its output without moving focus off the current one.
# `niri msg` reads a numeric name such as "10" as an index, so look the index up.
output=$1
name=$2

idx=$(niri msg -j workspaces |
	jq -r --arg output "$output" --arg name "$name" \
		'first(.[] | select(.output == $output and .name == $name) | .idx) // empty')
[[ -n $idx ]] || exit 0
focused=$(niri msg -j focused-output | jq -r '.name // empty')

niri msg action focus-monitor "$output"
niri msg action focus-workspace "$idx"
if [[ -n $focused ]]; then
	niri msg action focus-monitor "$focused"
fi
