# shellcheck shell=bash
# package.nix prepends the strict-mode header and defines roots_script.
# shellcheck disable=SC2154
remote=${PUSH_CACHE_HOST:-admin@falcon.cerberus-pollux.ts.net}
gcroots=${PUSH_CACHE_GCROOTS:-/home/admin/gcroots}
keep_days=30
push_key=${PUSH_CACHE_KEY:-$HOME/.ssh/push-cache_ed25519}

usage="usage: push-cache [--best-effort] <installable>..."
if [[ $# -eq 0 ]]; then
	echo "$usage" >&2
	exit 2
fi
if [[ $1 == -h || $1 == --help ]]; then
	echo "$usage"
	exit 0
fi
# A dedicated key avoids the touch prompt of the interactive key. Its
# authorized_keys entry is restricted to "nix-daemon --stdio", so it cannot run
# the roots script and falcon's own GC policy governs retention. ControlPath is
# off because a master opened with another identity would be reused.
use_roots=1
if [[ -f $push_key ]]; then
	use_roots=0
	export NIX_SSHOPTS="${NIX_SSHOPTS:-} -i $push_key -o IdentitiesOnly=yes -o IdentityAgent=none -o ControlMaster=no -o ControlPath=none"
fi
# For the git pre-push hook: report problems, but never fail or wait on a prompt.
if [[ $1 == --best-effort ]]; then
	shift
	# git exports these to hooks; they must not redirect nix's own git calls.
	unset GIT_DIR GIT_WORK_TREE
	# ssh keeps the first value of an option, so the caller's still win.
	export NIX_SSHOPTS="${NIX_SSHOPTS:-} -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15"
	# Probe before building. The push key may only run the nix daemon, so a plain
	# "ssh host true" fails with it; ask the daemon instead. The outer timeout
	# covers a server that accepts the connection and then stops responding.
	if ! timeout --foreground 10 nix store info --store "ssh-ng://$remote" >/dev/null; then
		echo "push-cache: warning: server $remote not reachable/responding; nothing pushed" >&2
	# A new process, because errexit is ignored in a function called by "if".
	elif ! "$0" "$@"; then
		echo "push-cache: warning: push failed; continuing" >&2
	fi
	exit 0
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

echo "push-cache: pushing $(wc -l <<<"$local_paths") locally built paths to $remote" >&2
# Locally built paths are unsigned; the remote user must be trusted.
nix copy --to "ssh-ng://$remote" --substitute-on-destination --no-check-sigs \
	--stdin <<<"$local_paths"

if [[ $use_roots -eq 0 ]]; then
	echo "push-cache: done (push key in use; no gcroots written)" >&2
	exit 0
fi

today=$(date -u +%Y%m%d)
cutoff=$(date -u -d "$keep_days days ago" +%Y%m%d)
read -ra ssh_opts <<<"${NIX_SSHOPTS:-}"
# %q makes each argument survive the remote login shell.
remote_command=$(printf '%q ' bash -c "$roots_script" push-cache-roots "$gcroots" "$today" "$cutoff")
# Expanding on the client is the point: the command is already quoted.
# shellcheck disable=SC2029
ssh "${ssh_opts[@]}" "$remote" "$remote_command" <<<"$local_paths"
echo "push-cache: done" >&2
