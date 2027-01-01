#!/usr/bin/env bash
set -euo pipefail

mode=${1:-}
tty=(-T)
case "$mode" in
generate | generate-diff) targets="host/$mode" ;;
# Home Manager activation needs no sudo, so no mode here needs a TTY.
hm-generate) targets=hm/generate ;;
hm-generate-diff) targets=hm/generate-diff ;;
hm-apply) targets='hm/generate-diff hm/apply' ;;
apply)
	if [[ ! -t 0 ]]; then
		echo 'dev-mac/apply needs an interactive terminal for sudo.' >&2
		exit 1
	fi
	tty=(-t)
	targets=host/apply
	;;
*) exit 2 ;;
esac

# Use the tracked Git flake source (including tracked edits), not a home or
# working-directory copy. Copy only that source, not any Linux build outputs.
source=$(nix flake metadata --no-write-lock-file --json . | jq -er .path)
if [[ ! $source =~ ^/nix/store/[a-z0-9]{32}-source$ ]]; then
	echo 'Expected a Git flake source in the Nix store.' >&2
	exit 1
fi

export NIX_SSHOPTS='-o StrictHostKeyChecking=yes -o ControlMaster=auto'
nix copy --to ssh://dev-mac "$source"
ssh -o StrictHostKeyChecking=yes -o ControlMaster=auto "${tty[@]}" -- dev-mac "
set -eu
[ \"\$(uname -sm)\" = 'Darwin arm64' ] && [ \"\$(scutil --get LocalHostName)\" = dev-mac ] || {
	echo 'SSH alias dev-mac did not reach the expected macOS host.' >&2
	exit 1
}
work=\$(mktemp -d)
trap 'rm -rf -- \"\$work\"' EXIT
cd \"\$work\"
make -f '$source/Makefile' $targets DARWIN_SOURCE='path:$source' DARWIN_HOST=dev-mac \\
	HM_SOURCE='path:$source' HM_HOST=dev-mac HM_BUILD_FLAGS=--no-write-lock-file
"
