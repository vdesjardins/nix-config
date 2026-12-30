#!/usr/bin/env bash
set -euo pipefail
mode=${1:?expected validate or revalidate}
state=${DAGU_VALIDATION_STATE:-/var/lib/dagu}
roots=${DAGU_VALIDATION_ROOTS:-/var/lib/nix-auto-update/gcroots}
mkdir -p "$roots"
issues=$state/validate-issues.txt
failed=$state/failed-step.txt
log=$state/validate.log
diagnostics=(env PYTHONPATH=scripts/flake-release-updater python3 -P -s -m flake_release_updater.validate_diagnostics)
: >"$issues"
trap 'echo "Validation infrastructure failed (line $LINENO)" >> "$issues"' ERR
: >"$log"
rm -f "$state"/validate-step-*.log
# A git flake omits untracked files, so stage fixes that add new ones.
# Not --intent-to-add: `git stash create` below fails on those entries.
git add --all
if [[ $mode == validate ]]; then
	rm -f "$failed"
fi
order=$("${diagnostics[@]}" order-targets --failed-step-file "$failed")
mapfile -t targets <<<"$order"

snapshot() {
	# Compare tracked working-tree content, not HEAD: updates may already be dirty.
	local tree
	tree=$(git stash create) || return 1
	printf '%s\n' "${tree:-HEAD}"
}

for target in "${targets[@]}"; do
	target_failed=false
	case $target in
	prek)
		cmd=(nix develop -c prek run -a)
		before=$(snapshot)
		;;
	*-system) cmd=(nix build ".#nixosConfigurations.${target%-system}.config.system.build.toplevel" --out-link "$roots/$target") ;;
	vince-*-home)
		host=${target#vince-}
		cmd=(nix build ".#homeConfigurations.\"vince@${host%-home}\".activationPackage" --out-link "$roots/$target")
		;;
	module-tests) cmd=(nix build .#checks.x86_64-linux.module-tests --out-link "$roots/$target") ;;
	*) exit 2 ;;
	esac
	step_log=$state/validate-step-$target.log
	if "${cmd[@]}" 2>&1 | tee "$step_log" | tee -a "$log"; then
		:
	elif [[ $target == prek ]] && grep -Fq 'files were modified by this hook' "$step_log" && ! grep -Eq '^ *- exit code:' "$step_log"; then
		after=$(snapshot)
		hooks=$(awk '/- hook id:/ {hook=$NF} /- files were modified by this hook/ {print hook}' "$step_log" | sort -u)
		if "${cmd[@]}" 2>&1 | tee "$step_log" | tee -a "$log"; then
			{
				printf 'Hooks: %s\n' "${hooks//$'\n'/, }"
				git diff --name-only "$before" "$after"
			} >>"$state/formatter-notes.txt"
		else
			target_failed=true
		fi
	else
		target_failed=true
	fi
	if [[ $target_failed == true ]]; then
		if ! grep -Fxq "$target" "$failed" 2>/dev/null; then printf '%s\n' "$target" >>"$failed"; fi
		if ! "${diagnostics[@]}" format-failure --step-id "$target" --command "${cmd[*]}" --step-log "$step_log" --combined-log "$log" --output "$issues"; then
			printf 'FAILED STEP: %s\n' "$target" >>"$issues"
			tail -n 150 "$step_log" >>"$issues"
		fi
		if [[ $mode == revalidate ]]; then exit 1; fi
	elif [[ -f $failed ]]; then
		sed -i "/^${target}$/d" "$failed"
	fi
done
if [[ $mode == validate ]]; then
	if [[ -s $state/update-packages-issues.txt ]]; then cat "$state/update-packages-issues.txt" >>"$issues"; fi
	warnings=$(grep -iE 'evaluation warning:|has been renamed|has been replaced|deprecated|obsolete' "$log" | sort -u || true)
	if [[ -n $warnings ]]; then printf 'DEPRECATION WARNINGS:\n%s\n' "$warnings" >>"$issues"; fi
fi
if [[ -s $failed ]]; then exit 1; fi
