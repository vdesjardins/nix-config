# shellcheck shell=bash
# Usage: behavior.sh <pi-roam store path> <daemon-check.mjs> <version>
set -euo pipefail

# Pi Roam starts only if root or its own user owns every folder above its config,
# which is not so for the build sandbox's /. Run again under a root we own.
if [[ ${PI_ROAM_TEST_ROOT:-} != 1 ]]; then
	exec bwrap --unshare-user --uid 0 --gid 0 \
		--tmpfs / --ro-bind /nix /nix --proc /proc --dev /dev --tmpfs /tmp \
		--ro-bind /etc/passwd /etc/passwd \
		--setenv PI_ROAM_TEST_ROOT 1 --setenv HOME /home --setenv TMPDIR /tmp \
		--dir /home --chdir /home \
		"$BASH" "$0" "$@"
fi

trap 'pi-roam stop --pi test >/dev/null 2>&1 || true' EXIT

# The output holds an owner link: keep it out of the build log.
pi-roam --pi test >/tmp/start.log 2>&1 || {
	sed -E 's,https?://[^[:space:]]+,<url>,g' /tmp/start.log >&2
	exit 1
}

[[ $(pi-roam --version) == "$3" ]]

port=$(pi-roam list --json | jq -er '.pis[] | select(.name == "test") | .port')
curl -fsS -o /tmp/page.html "http://127.0.0.1:$port/"
grep -qi "<html" /tmp/page.html
pi-roam status --pi test | grep -qE "listens on +127\.0\.0\.1$"

node "$2" "$1"
pi-roam stop --pi test
