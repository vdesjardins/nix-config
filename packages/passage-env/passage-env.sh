# shellcheck shell=bash
usage="usage: passage-env NAME=ENTRY... -- COMMAND [ARG]..."
export PASSAGE_AGE

while [[ ${1-} != -- ]]; do
	if [[ ${1-} != *=* ]]; then
		echo "$usage" >&2
		exit 2
	fi
	name=${1%%=*}
	entry=${1#*=}
	shift
	# Scoped consumers must read from their configured identity, not inherit credentials.
	if [[ ${PASSAGE_ENV_REQUIRE_ALL:-0} != 1 && -n ${!name-} ]]; then
		continue
	fi
	if value=$("$PASSAGE_BIN" "$entry" 2>/dev/null) && [[ -n $value ]]; then
		export "$name=$value"
	elif [[ ${PASSAGE_ENV_REQUIRE_ALL:-0} == 1 ]]; then
		echo "passage-env: cannot read required Passage entry $entry" >&2
		exit 1
	else
		# Some commands accept one of several credentials, so keep going.
		echo "passage-env: cannot read passage entry $entry; $name stays unset" >&2
	fi
done
shift
if (($# == 0)); then
	echo "$usage" >&2
	exit 2
fi
exec "$@"
