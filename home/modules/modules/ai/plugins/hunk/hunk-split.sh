# shellcheck shell=bash
if [[ ${1:-} == --in-pane ]]; then
	if [[ -n ${HUNK_SPLIT_HANDSHAKE:-} ]]; then
		printf '%s\n' "$$" >"$HUNK_SPLIT_HANDSHAKE/pid"
	fi
	exec hunk diff
fi

if (($# > 1)); then
	echo 'usage: hunk-split [worktree]' >&2
	exit 2
fi
repo=$(git -C "${1:-.}" rev-parse --show-toplevel)
repo=$(cd "$repo" && pwd -P)
state=$(mktemp -d)
trap 'rm -rf -- "$state"' EXIT
if [[ ${HERDR_ENV:-} == 1 ]]; then
	pane=$(herdr pane split --current --direction right --cwd "$repo" --focus --env "HUNK_SPLIT_HANDSHAKE=$state" | jq -er '.result.pane.pane_id')
	herdr pane run "$pane" 'hunk-split --in-pane' >&2
else
	block=${REX_BLOCK:-}
	if [[ -z $block ]]; then
		block=$(rex --autostart=false whoami --json | jq -er '.block_id // empty') || {
			echo 'Run hunk-split from a Rex or Herdr pane.' >&2
			exit 1
		}
	fi
	rex split -b "$block" --cwd "$repo" --env "HUNK_SPLIT_HANDSHAKE=$state" --shell=none -- "$0" --in-pane >&2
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
