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

for mode in generate generate-diff; do
	: >"$TRACE"
	bash "$helper" "$mode"
	[[ $(head -n 1 "$TRACE") == copy ]]
	grep -F "host/$mode DARWIN_SOURCE='path:$SOURCE' DARWIN_HOST=dev-mac" "$TRACE"
	! grep -Eq 'host/apply|sudo|switch' "$TRACE" || exit 1
done

for mode in hm-generate:hm/generate hm-generate-diff:hm/generate-diff \
	'hm-apply:hm/generate-diff hm/apply'; do
	: >"$TRACE"
	# No TTY: Home Manager activation needs no sudo.
	bash "$helper" "${mode%%:*}" </dev/null
	[[ $(head -n 1 "$TRACE") == copy ]]
	grep -F "Makefile' ${mode#*:} DARWIN_SOURCE=" "$TRACE"
	grep -F "HM_SOURCE='path:$SOURCE' HM_HOST=dev-mac" "$TRACE"
	! grep -Eq 'host/|sudo|switch' "$TRACE" || exit 1
done

: >"$TRACE"
if COPY_STATUS=1 bash "$helper" generate; then exit 1; fi
[[ $(<"$TRACE") == copy ]]

: >"$TRACE"
if bash "$helper" apply </dev/null; then exit 1; fi
if SOURCE='/tmp/not-a-store-path' bash "$helper" generate; then exit 1; fi
[[ ! -s $TRACE ]]
