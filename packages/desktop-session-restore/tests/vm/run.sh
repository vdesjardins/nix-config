#!/usr/bin/env bash
# Boot the guest on a fresh disk and report scenario.py's verdict.
set -euo pipefail
root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
nix build --impure -f "$root/packages/desktop-session-restore/tests/vm/niri-placement.nix" \
	--arg nixpkgs "(builtins.getFlake (toString $root)).inputs.nixpkgs" -o "$dir/vm"
mkdir "$dir/tmp"
(cd "$dir" && env -i PATH="$PATH" HOME="$dir" TMPDIR="$dir/tmp" USE_TMPDIR=1 \
	NIX_DISK_IMAGE="$dir/root.qcow2" timeout 600 "$dir/vm/bin/run-session-restore-niri-vm") |
	tee "$dir/console.log" | grep -E '^(ok |BAD|RESULT|Traceback|  |[A-Za-z]+Error)|WARNING|desktop_session_restore' || true
grep -q 'RESULT PASS' "$dir/console.log" || {
	tail -n 40 "$dir/console.log"
	exit 1
}
