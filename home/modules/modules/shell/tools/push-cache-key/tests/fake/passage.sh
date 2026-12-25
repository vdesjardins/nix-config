# shellcheck shell=bash
# Test double: a directory of files stands in for the vault.
case $1 in
show)
	[[ -z ${FAIL_DECRYPT:-} ]] || exit 1
	cat "$STATE/vault/$2.age"
	;;
insert)
	entry=${!#}
	mkdir -p "$STATE/vault/$(dirname "$entry")" && cat >"$STATE/vault/$entry.age"
	;;
*) exit 64 ;;
esac
