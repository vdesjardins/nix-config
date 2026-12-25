# shellcheck shell=bash
host=${PUSH_CACHE_HOST:-falcon.cerberus-pollux.ts.net}
push_key=${PUSH_CACHE_KEY:-$HOME/.ssh/cache-upload_ed25519}
signing_key=${PUSH_CACHE_SIGNING_KEY:-$HOME/.config/push-cache/signing-key}

usage="usage: push-cache [--best-effort] <installable>..."
if [[ $# -eq 0 ]]; then
	echo "$usage" >&2
	exit 2
fi
if [[ $1 == -h || $1 == --help ]]; then
	echo "$usage"
	exit 0
fi
best_effort=0
if [[ $1 == --best-effort ]]; then
	shift
	best_effort=1
	unset GIT_DIR GIT_WORK_TREE
fi

managed_socket() {
	command -v automation-ssh >/dev/null && automation-ssh socket cache-upload "$push_key" 2>/dev/null
}

report() {
	if managed_socket >/dev/null; then
		automation-ssh report cache-upload "$@" || :
	fi
}

push() {
	if [[ $# -eq 0 ]]; then
		echo "$usage" >&2
		exit 2
	fi
	if [[ ! $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]]; then
		echo "push-cache: PUSH_CACHE_HOST must be a hostname" >&2
		exit 2
	fi
	if [[ ! -f $push_key || ! -r $signing_key || ! -f $signing_key ]]; then
		echo "push-cache: configure the upload SSH and signing keys first" >&2
		exit 1
	fi
	if [[ $(stat -Lc '%a:%u' -- "$signing_key") != "600:$EUID" ]]; then
		echo "push-cache: signing key must be owned by the caller with mode 0600" >&2
		exit 1
	fi
	remote="ssh-ng://cache-upload@$host"
	# Nix 2.34 parses this with shell quoting. Never reuse another SSH session.
	printf -v NIX_SSHOPTS '%s -i %q' \
		'-o IdentitiesOnly=yes -o ControlMaster=no -o ControlPath=none -o StrictHostKeyChecking=yes' "$push_key"
	if agent_socket=$(managed_socket); then
		printf -v NIX_SSHOPTS '%s -o IdentityAgent=%q' "$NIX_SSHOPTS" "$agent_socket"
		if ((best_effort)) && ! automation-ssh ready cache-upload; then
			automation-ssh request cache-upload || :
			exit 20
		fi
	fi
	export NIX_SSHOPTS
	if ((best_effort)); then
		NIX_SSHOPTS+=" -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o ServerAliveCountMax=2"
		if ! timeout --foreground 10 nix store info --store "$remote" >/dev/null; then
			echo "push-cache: warning: server $host not reachable/responding; nothing pushed" >&2
			exit 21
		fi
	fi

	built=$(nix build --no-link --json "$@")
	drvs=$(jq -r '.[].drvPath // empty' <<<"$built")
	if [[ -z $drvs ]]; then
		echo "push-cache: no derivation to inspect; pass a flake installable" >&2
		exit 1
	fi
	mapfile -t drv_list <<<"$drvs"

	# The whole build closure, not just the runtime closure of the results:
	# "ultimate" marks the paths this machine built itself.
	closure=$(nix-store --query --requisites --include-outputs "${drv_list[@]}")
	local_paths=$(
		sed '/\.drv$/d' <<<"$closure" |
			nix path-info --json --json-format 1 --stdin |
			jq -r 'to_entries[] | select(.value.ultimate == true) | .key' |
			sort
	)
	if [[ -z $local_paths ]]; then
		echo "push-cache: no locally built paths to push" >&2
		exit 0
	fi

	echo "push-cache: pushing $(wc -l <<<"$local_paths") locally built paths to $host" >&2
	nix store sign --key-file "$signing_key" --stdin <<<"$local_paths"
	nix copy --to "$remote" --substitute-on-destination --stdin <<<"$local_paths"
	report success 'Upload completed.'
	echo "push-cache: done" >&2
}

# A subshell whose status is checked in an if would silently disable errexit.
if ((best_effort)); then
	set +e
	(
		set -e
		push "$@"
	)
	status=$?
	case $status in
	0) ;;
	20)
		echo "push-cache: warning: cache key unavailable; requested unlock, continuing" >&2
		report failure 'Cache warming skipped while the key is locked. Run automation-ssh unlock cache-upload.'
		;;
	21) report failure 'Cache warming skipped: could not connect to the cache uploader.' ;;
	*)
		echo "push-cache: warning: push failed; continuing" >&2
		report failure 'Cache warming failed during setup, build, signing, or upload. Check Git hook output.'
		;;
	esac
	exit 0
fi
push "$@"
