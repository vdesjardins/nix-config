# shellcheck shell=bash
# Test double: run the remote command locally, as a login shell would.
echo "$1" >>"$STATE/ssh-hosts"
bash -c "$2"
