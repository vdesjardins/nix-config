# shellcheck shell=bash
# Test double for the closure query and indirect root registration.
case $1 in
--query)
	printf '%s\n' /nix/store/aaa-top.drv /nix/store/bbb-local-dep \
		/nix/store/ccc-substituted /nix/store/ddd-local-top
	;;
--add-root) ln -sfn "$4" "$2" ;;
*) exit 64 ;;
esac
