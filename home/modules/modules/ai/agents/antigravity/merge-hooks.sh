#!/usr/bin/env bash
# Merge Nix-managed named hooks into a file other tools also write. The state
# file lists the names Nix wrote, so that dropped ones can be removed.
set -euo pipefail

jq=$1 source=$2 target=$3 state=$4

new_names=$("$jq" -c keys "$source")
old_names='[]'
[[ ! -f $state ]] || old_names=$("$jq" -c . "$state")
[[ $new_names != '[]' || $old_names != '[]' ]] || exit 0

mkdir -p "$(dirname "$target")"
tmp=$(mktemp "$target.XXXXXX")
trap 'rm -f "$tmp"' EXIT

current='{}'
[[ ! -s $target ]] || current=$(<"$target")
# shellcheck disable=SC2016 # jq variables, not shell ones.
"$jq" --argjson old "$old_names" --slurpfile new "$source" \
	'delpaths([$old[] | [.]]) + $new[0]' <<<"$current" >"$tmp"
mv "$tmp" "$target"

if [[ $new_names == '[]' ]]; then
	rm -f "$state"
else
	printf '%s\n' "$new_names" >"$state"
fi
