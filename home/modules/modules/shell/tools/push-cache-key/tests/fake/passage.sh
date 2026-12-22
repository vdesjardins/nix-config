# shellcheck shell=bash
# Test double: a directory of files stands in for the vault.
case $1 in
show) cat "$STATE/vault/$2" ;;
insert) mkdir -p "$STATE/vault/$(dirname "$4")" && cat >"$STATE/vault/$4" ;;
*) exit 64 ;;
esac
