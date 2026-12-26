# shellcheck shell=bash
in_pane=false
if [[ ${1:-} == --in-pane ]]; then
	in_pane=true
	shift
fi
watch=--watch
if [[ ${1:-} == --no-watch ]]; then
	watch=$1
	shift
fi
view=${1:-}
case $view in
--staged | --worktree) shift ;;
*) view= ;;
esac

if (($# > 1)) || [[ ${1:-} == -* ]]; then
	echo 'usage: hunk-split [--no-watch] [--staged | --worktree] [worktree]' >&2
	exit 2
fi
repo=$(git -C "${1:-.}" rev-parse --show-toplevel)
repo=$(cd "$repo" && pwd -P)

if [[ -z $view ]]; then
	if git -C "$repo" diff --cached --ita-invisible-in-index --quiet; then
		view=--worktree
	else
		status=$?
		((status == 1)) || exit "$status"
		view=--staged
		status=0
		git -C "$repo" diff --quiet || status=$?
		((status <= 1)) || exit "$status"
		untracked=$(git -C "$repo" ls-files --others --exclude-standard)
		if ((status == 1)) || [[ -n $untracked ]]; then
			echo 'Reviewing staged changes only; unstaged and untracked changes are left out, including any later edits to staged files. Use --worktree to review them.' >&2
		fi
	fi
fi

if $in_pane; then
	cd "$repo" || exit
	if [[ -n ${HUNK_SPLIT_HANDSHAKE:-} ]]; then
		printf '%s\n' "$$" >"$HUNK_SPLIT_HANDSHAKE/pid"
	fi
	if [[ $view == --staged ]]; then
		exec hunk diff "$watch" --staged
	fi
	exec hunk diff "$watch"
fi
state=$(mktemp -d)
trap 'rm -rf -- "$state"' EXIT
pane_args=(--in-pane)
if [[ $watch == --no-watch ]]; then
	pane_args+=("$watch")
fi
pane_args+=("$view")
if [[ ${HERDR_ENV:-} == 1 ]]; then
	pane=$(herdr pane split --current --direction right --cwd "$repo" --focus --env "HUNK_SPLIT_HANDSHAKE=$state" | jq -er '.result.pane.pane_id')
	herdr pane run "$pane" "hunk-split ${pane_args[*]}" >&2
else
	block=${REX_BLOCK:-}
	if [[ -z $block ]]; then
		block=$(rex --autostart=false whoami --json | jq -er '.block_id // empty') || {
			echo 'Run hunk-split from a Rex or Herdr pane.' >&2
			exit 1
		}
	fi
	rex split -b "$block" --cwd "$repo" --env "HUNK_SPLIT_HANDSHAKE=$state" --shell=none -- "$0" "${pane_args[@]}" >&2
fi

for ((attempt = 0; attempt < 50; attempt++)); do
	if [[ -s $state/pid ]] && read -r pid <"$state/pid"; then
		if review=$(hunk session list --json | jq -ce --arg repo "$repo" --argjson pid "$pid" '.sessions[] | select(.pid == $pid and .repoRoot == $repo) | {sessionId, repo: .repoRoot}'); then
			printf '%s\n' "$review"
			exit 0
		fi
	fi
	sleep 0.2
done
echo 'Hunk did not register; inspect the review pane (left open).' >&2
exit 1
