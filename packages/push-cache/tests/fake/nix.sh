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
	echo copy >>"$STATE/operations"
	echo "$*" >>"$STATE/copy-args"
	echo "${NIX_SSHOPTS:-}" >"$STATE/copy-sshopts"
	cat >"$STATE/copied"
	[[ -z ${FAIL_COPY:-} ]]
	;;
store)
	case $2 in
	sign)
		[[ $3 == --key-file && $4 == "$PUSH_CACHE_SIGNING_KEY" && $5 == --stdin ]] || exit 64
		[[ -z ${FAIL_SIGN:-} ]] || exit 1
		echo sign >>"$STATE/operations"
		cat >"$STATE/signed"
		;;
	info)
		[[ -z ${SSH_DOWN:-} ]] || exit 1
		if [[ -n ${SSH_HANG:-} ]]; then sleep 60; fi
		;;
	*) exit 64 ;;
	esac
	;;
*) exit 64 ;;
esac
