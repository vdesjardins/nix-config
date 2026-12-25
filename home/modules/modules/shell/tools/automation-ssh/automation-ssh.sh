# shellcheck shell=bash
# The package supplies manifest, socket_suffix and askpass.
# shellcheck disable=SC2154
{
	action=${1:-}
	identity=${2:-}
	socket=${XDG_RUNTIME_DIR:-}/$socket_suffix
	state=${XDG_STATE_HOME:-$HOME/.local/state}/automation-ssh
}

if [[ ! $identity =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
	echo 'usage: automation-ssh {status|unlock|request|socket|ready} <identity>' >&2
	exit 2
fi
if ! key=$(jq -er --arg id "$identity" '.[$id].keyFile' "$manifest"); then
	echo "automation-ssh: unknown identity: $identity" >&2
	exit 2
fi
if [[ -z ${XDG_RUNTIME_DIR:-} ]]; then
	echo 'automation-ssh: no user runtime directory' >&2
	exit 2
fi
export SSH_AUTH_SOCK=$socket
state+=/$identity

ready() {
	local fingerprint
	[[ -S $socket && -r $key ]] || return 1
	fingerprint=$(ssh-keygen -lf "$key" | awk 'NR == 1 {print $2}') || return 1
	[[ -n $fingerprint ]] || return 1
	ssh-add -l | awk -v fp="$fingerprint" '$2 == fp {found=1} END {exit !found}'
}

wait_for_socket() {
	for _ in {1..40}; do
		[[ ! -S $socket ]] || return 0
		sleep 0.05
	done
	echo 'automation-ssh: shared agent socket did not appear' >&2
	return 1
}

notify() {
	if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
		timeout 4 notify-send --app-name='Automation SSH' -- "$identity" "$1" || :
	fi
}

record() {
	local tmp
	umask 077
	mkdir -p "$state"
	tmp=$(mktemp "$state/.status.XXXXXX")
	printf '%s\t%s\n' "$(date -Iseconds)" "$2" >"$tmp"
	mv -fT -- "$tmp" "$state/$1"
}

recent() {
	local modified
	modified=$(stat -c %Y -- "$1" 2>/dev/null) || return 1
	(($(date +%s) - modified < 120))
}

case $action in
socket)
	[[ -z ${3:-} || $3 == "$key" ]] || exit 2
	printf '%s\n' "$socket"
	;;
ready)
	ready
	;;
request)
	ready && exit 0
	timeout 2 systemctl --user --no-block start "automation-ssh-unlock@$identity.service"
	;;
status)
	if ready; then
		echo "$identity: unlocked (no timer)"
	else
		echo "$identity: locked or unavailable"
	fi
	for file in unlock success failure; do
		if [[ -f $state/$file ]]; then
			printf '%s: ' "$file"
			cat "$state/$file"
		fi
	done
	;;
unlock)
	ready && exit 0
	systemctl --user start automation-ssh-agent.service
	wait_for_socket
	ssh-add "$key"
	record unlock 'Unlocked until agent restart or reboot.'
	;;
prompt)
	ready && exit 0
	umask 077
	mkdir -p "$state"
	exec 9>"$state/prompt.lock"
	flock -n 9 || exit 0
	recent "$state/prompt-attempt" && exit 0
	if [[ ! -r $key ]]; then
		record unlock 'Key missing; provision it before trying again.'
		notify 'Key missing; provision it before trying again.'
		exit 0
	fi
	if [[ -z ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
		record unlock "No desktop available. Run automation-ssh unlock $identity."
		exit 0
	fi
	wait_for_socket
	touch "$state/prompt-attempt"
	if [[ -n ${WAYLAND_DISPLAY:-} ]]; then export QT_QPA_PLATFORM=wayland; fi
	if SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force ssh-add "$key" </dev/null; then
		record unlock 'Unlocked until agent restart or reboot.'
		notify 'Unlocked. Future jobs can use this key until reboot or agent restart.'
	else
		record unlock "Still locked. Run automation-ssh unlock $identity to try again."
		notify "Still locked. Run automation-ssh unlock $identity to try again."
	fi
	;;
report)
	case ${3:-} in
	success) record success "${4:?missing status message}" ;;
	failure)
		message=${4:?missing status message}
		record failure "$message"
		umask 077
		exec 9>"$state/notify.lock"
		if flock -n 9 && ! recent "$state/notified"; then
			touch "$state/notified"
			timeout 2 systemd-run --user --quiet --collect --no-block -- \
				"$(command -v notify-send)" --app-name='Automation SSH' -- "$identity" "$message" || :
		fi
		;;
	*) exit 2 ;;
	esac
	;;
*) exit 2 ;;
esac
