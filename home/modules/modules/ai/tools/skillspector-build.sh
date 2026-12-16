#!/usr/bin/env bash
# Invoked by the Nix builder, once per unique installed layout.
set -euo pipefail
: "${python:?}" "${stage:?}" "${manifestPath:?}" "${out:?}" "${target:?}" "${collection:?}"
: "${scanner:?}" "${reporter:?}" "${block:?}" "${verbose:?}" "${threshold:?}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$python" "$stage" "$manifestPath" "$work/skills"
: >"$out"
shopt -s nullglob dotglob
for skill in "$work/skills"/*; do
	label=$target
	if [[ $collection == 1 ]]; then label="$label/${skill##*/}"; fi
	rm -f "$work/report.json"
	status=0
	"$scanner" scan "$skill" "$@" --format json --output "$work/report.json" >/dev/null 2>"$work/stderr" || status=$?
	if ! "$python" "$reporter" "$work/report.json" "$label" "$block" "$verbose" "$threshold" 2>>"$out" || [[ $status != 0 ]]; then
		cat "$out" >&2
		printf 'SkillSpector: build blocked for %q (scanner exit %s)\n' "$label" "$status" >&2
		exit 1
	fi
done
