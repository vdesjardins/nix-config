# shellcheck shell=bash
# Test double: run the remote command locally, as a login shell would.
while [[ $1 == -* ]]; do
	echo "$1 $2" >>"$STATE/ssh-opts"
	[[ $1 == -o || $1 == -i ]] && shift
	shift
done
[[ -z ${SSH_DOWN:-} ]] || exit 255
[[ -z ${SSH_HANG:-} ]] || exec sleep 60
echo "$1" >>"$STATE/ssh-hosts"
bash -c "$2"
