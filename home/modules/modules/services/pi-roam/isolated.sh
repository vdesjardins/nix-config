#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ ${1:-} == --inside ]]; then
	roam=$2 socat=$3
	"$socat" UNIX-LISTEN:/bridge/ui.sock,fork,mode=0600 TCP:127.0.0.1:8800 &
	"$socat" UNIX-LISTEN:/bridge/oauth.sock,fork,mode=0600 TCP:127.0.0.1:1455 &
	"$roam" server --pi default --host 127.0.0.1 --port 8800 >/dev/null &
	server=$!
	for ((i = 0; i < 40; i++)); do
		if "$5" -fsS http://127.0.0.1:8800/ -o /dev/null 2>/dev/null; then
			"$roam" login --pi default --link
			break
		fi
		kill -0 "$server"
		"$4" .25
	done
	wait -n
	exit 1
fi

state=$1 runtime=$2 policy=$3
for dir in "$state" "$state/home" "$state/config" "$runtime"; do
	if [[ ! -d $dir || ! -O $dir || $(realpath -e -- "$dir") != "$dir" ]]; then
		printf 'Pi Roam requires an existing, owned directory without symlinks: %s\n' "$dir" >&2
		exit 1
	fi
done
for dir in "$state" "$runtime"; do
	[[ $(stat -c %a -- "$dir") == 700 ]] || exit 1
done

work=$(mktemp -d "$runtime/instance.XXXXXXXX")
bridge=$work/bridge
mkdir "$bridge"
# shellcheck disable=SC2329 # Called by the EXIT trap.
cleanup() {
	trap - EXIT
	jobs -pr | xargs -r kill 2>/dev/null || true
	wait || true
	rm -rf -- "$work"
	rm -f -- "$runtime/login.txt"
}
trap cleanup EXIT
trap 'exit 0' TERM INT

install -m 0444 "$policy" "$work/pi.json"
printf 'roam:x:0:0:Pi Roam:/var/lib/pi-roam:/bin/sh\n' >"$work/passwd"
# The host stub resolver is not reachable from this network namespace.
awk '/^nameserver [0-9]+\./ { print; found = 1; exit } END { if (!found) exit 1 }' \
	/run/systemd/resolve/resolv.conf >"$work/resolv.conf"

bash_exe=$(command -v bash)
socat_exe=$(command -v socat)
bwrap --unshare-all --uid 0 --gid 0 --die-with-parent --clearenv \
	--ro-bind /nix/store /nix/store --proc /proc --dev /dev --tmpfs /tmp \
	--ro-bind "$work/passwd" /etc/passwd \
	--ro-bind "$work/resolv.conf" /etc/resolv.conf \
	--ro-bind "$work/pi.json" /etc/pi/pi.json \
	--ro-bind /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt \
	--ro-bind "$bash_exe" /bin/sh \
	--bind "$state/home" /var/lib/pi-roam --bind "$state/config" /config/pi \
	--bind "$bridge" /bridge \
	--setenv HOME /var/lib/pi-roam --setenv XDG_CONFIG_HOME /config \
	--setenv XDG_RUNTIME_DIR /tmp --setenv SSL_CERT_FILE /etc/ssl/certs/ca-certificates.crt \
	--chdir /var/lib/pi-roam --info-fd 3 \
	"$bash_exe" "$0" --inside "$(command -v pi-roam)" "$socat_exe" \
	"$(command -v sleep)" "$(command -v curl)" \
	3>"$work/info" >"$work/login.txt" &
sandbox=$!
for ((i = 0; i < 40; i++)); do
	[[ -s $work/info ]] && break
	kill -0 "$sandbox"
	sleep .25
done
pid=$(jq -er '."child-pid" | numbers' "$work/info")
slirp4netns --configure --disable-host-loopback --enable-seccomp \
	--userns-path="/proc/$pid/ns/user" --ready-fd=1 "$pid" tap0 >"$work/ready" &
network=$!
for ((i = 0; i < 40; i++)); do
	if [[ -s $work/ready && -S $bridge/ui.sock && -S $bridge/oauth.sock ]]; then
		break
	fi
	kill -0 "$network" "$sandbox"
	sleep .25
done
[[ -s $work/ready && -S $bridge/ui.sock && -S $bridge/oauth.sock ]]
socat TCP-LISTEN:8800,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:"$bridge/ui.sock" &
socat TCP-LISTEN:1455,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:"$bridge/oauth.sock" &
for ((i = 0; i < 40; i++)); do
	if [[ -s $work/login.txt ]]; then
		install -m 0600 "$work/login.txt" "$runtime/login.txt"
		break
	fi
	kill -0 "$network" "$sandbox"
	sleep .25
done
[[ -s $runtime/login.txt ]]
wait -n
exit 1
