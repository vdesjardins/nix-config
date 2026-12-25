# shellcheck shell=bash
[[ $2 == cache-upload ]] || exit 2
case $1 in
socket)
	[[ ${MANAGED_AGENT:-0} == 1 && $3 == "$PUSH_CACHE_KEY" ]] || exit 2
	printf '%s\n' "$STATE/agent.sock"
	;;
ready) [[ ${LOCKED_KEY:-0} != 1 ]] ;;
request) touch "$STATE/unlock-requested" ;;
report)
	printf '%s\n' "$3" >>"$STATE/agent-reports"
	printf '%s\n' "$4" >>"$STATE/agent-messages"
	;;
*) exit 2 ;;
esac
