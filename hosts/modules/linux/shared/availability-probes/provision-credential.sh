# shellcheck shell=bash
# Usage: provision-credential.sh <passage> <entry> <destination>
# Copies the first line of a Passage entry into a root-only file. The file must
# exist afterwards, even empty: systemd LoadCredential refuses to start the unit
# without it, which would take down every probe of the protocol exporter.
set -u
passage=$1 entry=$2 destination=$3

umask 077
mkdir -p "$(dirname "$destination")"

if content="$("$passage" "$entry" 2>/dev/null)" && [ -n "$content" ]; then
	printf '%s\n' "${content%%$'\n'*}" >"$destination.tmp"
	if cmp -s "$destination.tmp" "$destination"; then
		rm -f "$destination.tmp"
	else
		mv -f "$destination.tmp" "$destination"
	fi
else
	echo "Warning: passage secret $entry not found; keeping the existing credential or an empty one." >&2
	[ -e "$destination" ] || : >"$destination"
fi
