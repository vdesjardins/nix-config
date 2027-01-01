#!/usr/bin/env bash
set -euo pipefail
makefile=$1
mkdir bin work
export PATH="$PWD/bin:$PATH"
export TRACE="$PWD/trace" HOME="$PWD/home" USER=tester
unset XDG_STATE_HOME
mkdir -p "$HOME/.local/state/nix/profiles/home-manager"
profile="$HOME/.local/state/nix/profiles/home-manager"

printf '#!%s\n' "$BASH" >bin/uname
cat >>bin/uname <<'EOS'
case "$1" in
-o) echo Darwin ;;
--nodename) echo dev-mac ;;
esac
EOS
printf '#!%s\n' "$BASH" >bin/nix
cat >>bin/nix <<'EOS'
set -eu
echo "nix $*" >>"$TRACE"
mkdir -p result
printf '#!%s\necho activate >>"$TRACE"\n' "$BASH" >result/activate
chmod +x result/activate
EOS
printf '#!%s\n' "$BASH" >bin/nvd
cat >>bin/nvd <<'EOS'
echo "nvd $*" >>"$TRACE"
exit "${NVD_STATUS:-0}"
EOS
chmod +x bin/*
cp "$makefile" work/Makefile
cd work

run() {
	: >"$TRACE"
	make "$@"
}
build='nix build ./#homeConfigurations.tester@dev-mac.activationPackage'

run dev-mac/hm-generate
[[ $(<"$TRACE") == "$build" ]]

run dev-mac/hm-generate-diff
[[ $(<"$TRACE") == "$build"$'\n'"nvd diff $profile ./result" ]]

run dev-mac/hm-apply
[[ $(<"$TRACE") == "$build"$'\n'"nvd diff $profile ./result"$'\n'activate ]]

if NVD_STATUS=1 run dev-mac/hm-apply; then exit 1; fi
! grep -q activate "$TRACE" || exit 1

rmdir "$profile"
run dev-mac/hm-apply
[[ $(<"$TRACE") == "$build"$'\n'activate ]]
