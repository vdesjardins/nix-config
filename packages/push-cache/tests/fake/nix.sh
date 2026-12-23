# shellcheck shell=bash
# Test double: "ultimate" is true for paths whose name contains "local".
case $1 in
build)
	echo "$*" >>"$STATE/build-args"
	[[ -z ${FAIL_BUILD:-} ]] || exit 1
	echo '[{"drvPath":"/nix/store/aaa-top.drv","outputs":{}}]'
	;;
path-info)
	jq -Rn '[inputs | {key: ., value: {ultimate: test("local")}}] | from_entries'
	;;
copy)
	echo "$*" >>"$STATE/copy-args"
	echo "${NIX_SSHOPTS:-}" >"$STATE/copy-sshopts"
	cat >"$STATE/copied"
	[[ -z ${FAIL_COPY:-} ]]
	;;
store)
	# "nix store info --store ssh-ng://host": nix opens the connection with ssh.
	read -ra ssh_opts <<<"${NIX_SSHOPTS:-}"
	ssh "${ssh_opts[@]}" "${3#ssh-ng://}" true
	;;
*) exit 64 ;;
esac
