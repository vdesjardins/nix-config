# shellcheck shell=bash
# Usage: crit-set-open-cmd COMMAND XDG_CONFIG LEGACY_CONFIG
# An empty COMMAND removes a previously managed open_cmd.
command=$1
xdg=$2
legacy=$3

# Same choice as crit's own, so a legacy install keeps reading the file it uses.
config=$xdg
if [ ! -e "$xdg" ] && { [ -e "$legacy" ] || [ -d "${legacy%/*}/.crit" ]; }; then
	config=$legacy
fi

if [ -e "$config" ]; then
	config=$(realpath "$config")
	if ! current=$(jq -er '.open_cmd // ""' "$config"); then
		echo "crit: cannot read $config, open_cmd left unchanged" >&2
		exit 0
	fi
else
	current=
fi

# An open_cmd set by hand is the user's to keep.
case $current in
"" | /nix/store/*-crit-open-cmd) ;;
*) exit 0 ;;
esac
[ "$current" != "$command" ] || exit 0

mkdir -p "${config%/*}"
# mktemp creates the file 0600, which matters because it can hold crit's token.
next=$(mktemp "$config.XXXXXX")
trap 'rm -f "$next"' EXIT
if [ -e "$config" ]; then cat "$config"; else echo '{}'; fi |
	jq --arg command "$command" \
		'if $command == "" then del(.open_cmd) else .open_cmd = $command end' >"$next"
mv "$next" "$config"
