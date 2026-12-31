#!/usr/bin/env bash
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: quickshell-dev [options] [-- <extra qs args>]

Launch the Quickshell prototype with live QML hot-reload against a writable
source tree, coexisting safely alongside Waybar, Dunst, and Rofi.

Options:
  -s, --source DIR       Path to the QML shell/ directory (defaults to local
                         repo shell/, QUICKSHELL_DEFAULT_SOURCE, or installed config)
  -p, --position EDGE    Override bar edge: top | bottom (default: top in dev
                         mode so it sits cleanly opposite bottom Waybar)
      --style STYLE      Override bar style: island | glassy | opaque
      --no-exclusive     Disable layer-shell exclusive zone reservation
      --manifest FILE    Use a custom manifest.json path
      --theme FILE       Use a custom theme.json path
      --dry-run          Print the resolved environment and command without exec
  -h, --help             Show this help message
EOF
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source_dir="${QUICKSHELL_DEFAULT_SOURCE:-}"
position="top"
style=""
no_exclusive=0
manifest_path="${QUICKSHELL_MANIFEST_PATH:-${QUICKSHELL_DEFAULT_MANIFEST:-}}"
theme_path="${QUICKSHELL_THEME_PATH:-${QUICKSHELL_DEFAULT_THEME:-}}"
dry_run=0
extra_args=()

while (($# > 0)); do
	case "$1" in
	-s | --source)
		source_dir="$2"
		shift 2
		;;
	-p | --position)
		position="$2"
		shift 2
		;;
	--style)
		style="$2"
		shift 2
		;;
	--no-exclusive)
		no_exclusive=1
		shift
		;;
	--manifest)
		manifest_path="$2"
		shift 2
		;;
	--theme)
		theme_path="$2"
		shift 2
		;;
	--dry-run)
		dry_run=1
		shift
		;;
	-h | --help)
		usage
		exit 0
		;;
	--)
		shift
		extra_args+=("$@")
		break
		;;
	*)
		echo "quickshell-dev: unknown option: $1" >&2
		usage >&2
		exit 2
		;;
	esac
done

case "$position" in
top | bottom) ;;
*)
	echo "quickshell-dev: invalid --position '$position' (expected top or bottom)" >&2
	exit 2
	;;
esac

if [[ -n $style ]]; then
	case "$style" in
	island | glassy | opaque) ;;
	*)
		echo "quickshell-dev: invalid --style '$style' (expected island, glassy, or opaque)" >&2
		exit 2
		;;
	esac
fi

if [[ -z $source_dir ]]; then
	if [[ -f "$PWD/home/modules/modules/desktop/extensions/quickshell/shell/shell.qml" ]]; then
		source_dir="$PWD/home/modules/modules/desktop/extensions/quickshell/shell"
	elif [[ -f "$script_dir/shell/shell.qml" ]]; then
		source_dir="$script_dir/shell"
	elif [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/default/shell.qml" ]]; then
		source_dir="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/default"
	else
		echo "quickshell-dev: could not locate shell/shell.qml; pass --source DIR" >&2
		exit 1
	fi
fi

if [[ ! -f "$source_dir/shell.qml" ]]; then
	echo "quickshell-dev: '$source_dir/shell.qml' does not exist" >&2
	exit 1
fi

tmp_dir=""
cleanup() {
	if [[ -n $tmp_dir && -d $tmp_dir ]]; then
		rm -rf "$tmp_dir"
	fi
}
trap cleanup EXIT

if [[ -n $manifest_path && -f $manifest_path ]]; then
	if [[ -n $position || -n $style || $no_exclusive -eq 1 ]]; then
		tmp_dir="$(mktemp -d)"
		patched_manifest="$tmp_dir/manifest.json"
		# shellcheck disable=SC2016
		jq_filter='.bar.position = $pos'
		if [[ -n $style ]]; then
			jq_filter="$jq_filter | .bar.style = \$style"
		fi
		if [[ $no_exclusive -eq 1 ]]; then
			jq_filter="$jq_filter | .bar.exclusiveZone = false"
		fi
		jq --arg pos "$position" --arg style "$style" "$jq_filter" "$manifest_path" >"$patched_manifest"
		manifest_path="$patched_manifest"
	fi
fi

qs_bin="${QUICKSHELL_BIN:-qs}"

if [[ $dry_run -eq 1 ]]; then
	printf 'QUICKSHELL_SOURCE=%s\n' "$source_dir"
	printf 'QUICKSHELL_MANIFEST_PATH=%s\n' "$manifest_path"
	printf 'QUICKSHELL_THEME_PATH=%s\n' "$theme_path"
	printf 'QUICKSHELL_DEV_POSITION=%s\n' "$position"
	printf 'QUICKSHELL_DEV_STYLE=%s\n' "$style"
	printf 'QUICKSHELL_DEV_NO_EXCLUSIVE=%s\n' "$no_exclusive"
	printf 'CMD=%s -p %s' "$qs_bin" "$source_dir"
	if ((${#extra_args[@]} > 0)); then
		printf ' %s' "${extra_args[@]}"
	fi
	printf '\n'
	exit 0
fi

export QUICKSHELL_MANIFEST_PATH="$manifest_path"
export QUICKSHELL_THEME_PATH="$theme_path"
export QUICKSHELL_DEV_POSITION="$position"
export QUICKSHELL_DEV_STYLE="$style"
export QUICKSHELL_DEV_NO_EXCLUSIVE="$no_exclusive"

# Keep hot-reload active in the foreground; Ctrl+C exits cleanly and triggers trap cleanup.
"$qs_bin" -p "$source_dir" "${extra_args[@]}"
