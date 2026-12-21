#!/usr/bin/env bash
# Runs on the cache host: root the store paths read from stdin, then drop
# push-cache roots dated before the cutoff. Other roots are left alone.
set -euo pipefail

dir=$1 today=$2 cutoff=$3
mkdir -p "$dir"

while IFS= read -r path; do
	name=${path##*/}
	# Truncated to stay within the file name length limit.
	nix-store --add-root "$dir/push-cache-$today-${name:0:200}" \
		--realise "$path" </dev/null >/dev/null
done

shopt -s nullglob
for root in "$dir"/push-cache-*; do
	[[ -L $root && ${root##*/} =~ ^push-cache-([0-9]{8})- ]] || continue
	if ((10#${BASH_REMATCH[1]} < 10#$cutoff)); then
		rm -- "$root"
	fi
done
