#!/usr/bin/env bash
set -euo pipefail
helper=$1
mkdir bin
export PATH="$PWD/bin:$PATH"
export SOURCE=/nix/store/0123456789abcdfghijklmnpqrsvwxyz-source
export TRACE="$PWD/trace"
printf '#!%s\n' "$BASH" >bin/nix
cat >>bin/nix <<'EOF'
set -eu
case "$1" in
	flake) printf '{"path":"%s"}\n' "$SOURCE" ;;
	copy)
		[[ $NIX_SSHOPTS == *StrictHostKeyChecking=yes* ]]
		[[ $* == "copy --to ssh://dev-mac $SOURCE" ]]
		echo copy >>"$TRACE"
		exit "${COPY_STATUS:-0}"
		;;
	*) exit 1 ;;
esac
EOF
printf '#!%s\n' "$BASH" >bin/ssh
cat >>bin/ssh <<'EOF'
set -eu
[[ $1 == -o && $2 == StrictHostKeyChecking=yes && $5 == -T && $7 == dev-mac ]]
printf '%s\n' "$8" >>"$TRACE"
EOF
chmod +x bin/*

: >"$TRACE"
bash "$helper"
[[ $(head -n 1 "$TRACE") == copy ]]
grep -F "check/darwin DARWIN_SOURCE='path:$SOURCE' DARWIN_HOST=dev-mac" "$TRACE"
! grep -Eq 'host/apply|sudo|switch' "$TRACE" || exit 1

: >"$TRACE"
if COPY_STATUS=1 bash "$helper"; then exit 1; fi
[[ $(<"$TRACE") == copy ]]

: >"$TRACE"
if SOURCE='/tmp/not-a-store-path' bash "$helper"; then exit 1; fi
[[ ! -s $TRACE ]]
