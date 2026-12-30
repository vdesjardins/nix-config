#!/usr/bin/env bash
# Exercises the generated activation snippets for snmp-exporter, mosquitto, and
# users/admin against a fake passage binary: provisioning, permissions,
# idempotency (no rewrite when unchanged), rotation, missing-entry handling,
# the snmp_exporter start-time config render against a real snmpd, and the
# Mosquitto ACL and monitoring login against a real broker.
set -euo pipefail

work=$(mktemp -d)
broker=
trap '[ -z "$broker" ] || kill "$broker" 2>/dev/null || true; rm -rf "$work"' EXIT
fail=0

# shellcheck disable=SC2329
eq_file() { [ "$(cat "$1")" = "$2" ]; }
t() {
	local name=$1
	shift
	if "$@"; then
		echo "PASS $name"
	else
		echo "FAIL $name"
		fail=1
	fi
}

mkdir -p "$work/bin"
shebang="#!$BASH"
{
	echo "$shebang"
	# shellcheck disable=SC2016
	echo '[ -f "$FAKE_STORE/$1" ] && cat "$FAKE_STORE/$1"'
} >"$work/bin/passage"
printf '%s\nexit 0\n' "$shebang" >"$work/bin/chown"
{
	echo "$shebang"
	cat <<'SH'
args=()
while [ $# -gt 0 ]; do case $1 in -o | -g) shift 2 ;; *) args+=("$1"); shift ;; esac; done
exec mkdir -p "${args[@]: -1}"
SH
} >"$work/bin/install"
chmod +x "$work"/bin/*

export FAKE_STORE="$work/store"
mkdir -p \
	"$FAKE_STORE/hosts/test-host/snmp-exporter" \
	"$FAKE_STORE/hosts/test-host/mosquitto" \
	"$FAKE_STORE/hosts/test-host/users/admin"

run_script() {
	local script=$1
	PATH="$work/bin:$PATH" bash "$script" 2>"$work/stderr" || {
		echo "activation failed ($script):" >&2
		cat "$work/stderr" >&2
		return 1
	}
}

# --- 1. snmp-exporter ---
sed \
	-e "s|$PASSAGE/bin/passage|$work/bin/passage|g" \
	-e "s|/var/lib/snmp-exporter|$work/snmp|g" \
	"$SNMP_SCRIPT" >"$work/snmp-activate.sh"
snmp_env="$work/snmp/env"

t snmp-config-has-placeholders bash -c "
  grep -q 'SNMP_COMMUNITY_TRENDNET_SWITCH_V2' '$SNMP_CONFIG' &&
  grep -q 'SNMP_COMMUNITY_OMADA_EAP_V2' '$SNMP_CONFIG' &&
  grep -q 'SNMP_COMMUNITY_UCG_V2' '$SNMP_CONFIG'
"

printf 'comm-switch-1\n' >"$FAKE_STORE/hosts/test-host/snmp-exporter/trendnet-switch-v2"
printf 'comm-eap-1\n' >"$FAKE_STORE/hosts/test-host/snmp-exporter/omada-eap-v2"
printf 'comm-ucg-1\n' >"$FAKE_STORE/hosts/test-host/snmp-exporter/ucg-v2"
run_script "$work/snmp-activate.sh"
t snmp-provisions-env bash -c "
  grep -qx 'SNMP_COMMUNITY_TRENDNET_SWITCH_V2=comm-switch-1' '$snmp_env' &&
  grep -qx 'SNMP_COMMUNITY_OMADA_EAP_V2=comm-eap-1' '$snmp_env' &&
  grep -qx 'SNMP_COMMUNITY_UCG_V2=comm-ucg-1' '$snmp_env'
"
t snmp-mode-is-0600 test "$(stat -c %a "$snmp_env")" = 600
t snmp-no-warnings-when-present test ! -s "$work/stderr"

# Runs the unit's ExecStartPre the way systemd would, with the env file loaded.
snmp_rendered="$work/run/config.yml"
mkdir -p "$work/run"
render_cmd=${SNMP_RENDER//\/run\/snmp-exporter/$work\/run}
render() (
	set -a
	# shellcheck disable=SC1090
	source "$1"
	set +a
	bash -c "$render_cmd" 2>"$work/stderr"
)

t snmp-render-succeeds render "$snmp_env"
t snmp-render-leaves-no-placeholder bash -c "! grep -q 'SNMP_COMMUNITY_' '$snmp_rendered'"
t snmp-render-sets-communities bash -c "
  grep -q 'comm-switch-1' '$snmp_rendered' &&
  grep -q 'comm-eap-1' '$snmp_rendered' &&
  grep -q 'comm-ucg-1' '$snmp_rendered'
"
t snmp-render-mode-is-0600 test "$(stat -c %a "$snmp_rendered")" = 600
t snmp-render-is-valid snmp_exporter --dry-run --config.file="$snmp_rendered"

for case in missing empty; do
	rm -f "$snmp_rendered"
	if [ "$case" = missing ]; then
		grep -v UCG "$snmp_env" >"$work/bad-env"
	else
		sed 's/^\(SNMP_COMMUNITY_UCG_V2=\).*/\1/' "$snmp_env" >"$work/bad-env"
	fi
	if render "$work/bad-env"; then rc=0; else rc=1; fi
	t "snmp-render-$case-rejected" test "$rc" = 1
	t "snmp-render-$case-names-variable" grep -q 'SNMP_COMMUNITY_UCG_V2 is unset or empty' "$work/stderr"
	t "snmp-render-$case-writes-nothing" test ! -e "$snmp_rendered"
	t "snmp-render-$case-does-not-leak" bash -c "! grep -q 'comm-' '$work/stderr'"
done

# A real agent drops requests carrying the wrong community, so a scrape that
# returns data proves the exporter sent the secret.
printf 'rocommunity %s 127.0.0.1\n' 'comm-e2e#1' >"$work/snmpd.conf"
sed 's/^\(SNMP_COMMUNITY_TRENDNET_SWITCH_V2=\).*/\1comm-e2e#1/' "$snmp_env" >"$work/e2e-env"
SNMP_PERSISTENT_DIR="$work/snmpd-state" snmpd -f -Lo -C -c "$work/snmpd.conf" \
	udp:127.0.0.1:11161 >"$work/snmpd.log" 2>&1 &
snmpd_pid=$!
render "$work/e2e-env"
snmp_exporter --config.file="$snmp_rendered" --web.listen-address=127.0.0.1:19116 \
	>"$work/exporter.log" 2>&1 &
exporter_pid=$!
curl -sS --retry 20 --retry-delay 1 --retry-connrefused --max-time 60 -o "$work/scrape" \
	'http://127.0.0.1:19116/snmp?target=127.0.0.1:11161&auth=trendnet_switch_v2&module=if_mib' || true
kill "$snmpd_pid" "$exporter_pid" || true
t snmp-exporter-scrapes-agent grep -q '^sysUpTime ' "$work/scrape"

# Quotes and YAML syntax in a community must survive the render unchanged.
e2e_community='comm-"e2e": #1'
(
	set -a
	# shellcheck disable=SC1090
	source "$snmp_env"
	export SNMP_COMMUNITY_TRENDNET_SWITCH_V2=$e2e_community
	bash -c "$render_cmd"
)
t snmp-render-quotes-special-characters grep -qF 'community: "comm-\"e2e\": #1"' "$snmp_rendered"

touch -d '2001-01-01' "$snmp_env" 2>/dev/null || true
before=$(stat -c %Y "$snmp_env")
run_script "$work/snmp-activate.sh"
t snmp-unchanged-not-rewritten test "$(stat -c %Y "$snmp_env")" = "$before"

printf 'comm-ucg-2\n' >"$FAKE_STORE/hosts/test-host/snmp-exporter/ucg-v2"
run_script "$work/snmp-activate.sh"
t snmp-rotation-rewrites grep -qx 'SNMP_COMMUNITY_UCG_V2=comm-ucg-2' "$snmp_env"

rm "$FAKE_STORE/hosts/test-host/snmp-exporter/ucg-v2"
run_script "$work/snmp-activate.sh"
t snmp-missing-warns-by-name grep -q 'passage secret hosts/test-host/snmp-exporter/ucg-v2 not found' "$work/stderr"
t snmp-missing-preserves-existing grep -qx 'SNMP_COMMUNITY_UCG_V2=comm-ucg-2' "$snmp_env"
t snmp-warning-does-not-leak bash -c "! grep -q 'comm-' '$work/stderr'"

# --- 2. mosquitto ---
sed \
	-e "s|$PASSAGE/bin/passage|$work/bin/passage|g" \
	-e "s|/var/lib/mosquitto|$work/mosquitto|g" \
	"$MOSQUITTO_SCRIPT" >"$work/mosquitto-activate.sh"
mosquitto_pw="$work/mosquitto/pwfile"

# Missing entry on fresh host creates an empty fail-closed file so bind mount succeeds.
run_script "$work/mosquitto-activate.sh"
t mosquitto-missing-creates-empty-file test -f "$mosquitto_pw"
t mosquitto-missing-empty-content test ! -s "$mosquitto_pw"
t mosquitto-missing-mode-0400 test "$(stat -c %a "$mosquitto_pw")" = 400
t mosquitto-missing-warns grep -q 'passage secret hosts/test-host/mosquitto/pwfile not found' "$work/stderr"

# shellcheck disable=SC2016
pw1='root:$7$101$FAKE-SALT-1$FAKE-HASH-1'
# shellcheck disable=SC2016
pw2='root:$7$101$FAKE-SALT-2$FAKE-HASH-2'

printf '%s\n' "$pw1" >"$FAKE_STORE/hosts/test-host/mosquitto/pwfile"
run_script "$work/mosquitto-activate.sh"
t mosquitto-provisions-pwfile eq_file "$mosquitto_pw" "$pw1"
t mosquitto-mode-is-0400 test "$(stat -c %a "$mosquitto_pw")" = 400
t mosquitto-no-warnings-when-present bash -c "! grep -q 'mosquitto/pwfile not found' '$work/stderr'"

touch -d '2001-01-01' "$mosquitto_pw" 2>/dev/null || true
before=$(stat -c %Y "$mosquitto_pw")
run_script "$work/mosquitto-activate.sh"
t mosquitto-unchanged-not-rewritten test "$(stat -c %Y "$mosquitto_pw")" = "$before"

printf '%s\n' "$pw2" >"$FAKE_STORE/hosts/test-host/mosquitto/pwfile"
run_script "$work/mosquitto-activate.sh"
t mosquitto-rotation-rewrites eq_file "$mosquitto_pw" "$pw2"

# Missing entry after provisioning preserves existing pwfile rather than clobbering it.
rm "$FAKE_STORE/hosts/test-host/mosquitto/pwfile"
run_script "$work/mosquitto-activate.sh"
t mosquitto-missing-preserves-existing eq_file "$mosquitto_pw" "$pw2"
t mosquitto-warning-does-not-leak bash -c "! grep -q 'FAKE-HASH' '$work/stderr'"

# --- 2b. mosquitto monitoring account ---
acl="$work/mosquitto/aclfile"
monitor="$work/mosquitto-monitor/credential"
entry="$FAKE_STORE/hosts/test-host/mosquitto/monitor-password"

t monitor-missing-creates-empty-credential test -f "$monitor" -a ! -s "$monitor"

printf 'FAKE-MONITOR-PW\nnotes: second line\n' >"$entry"
run_script "$work/mosquitto-activate.sh"
t monitor-provisions-credential eq_file "$monitor" falcon-probe:FAKE-MONITOR-PW
t monitor-credential-mode-is-0400 test "$(stat -c %a "$monitor")" = 400

rm "$entry"
run_script "$work/mosquitto-activate.sh"
t monitor-missing-preserves-existing eq_file "$monitor" falcon-probe:FAKE-MONITOR-PW
t monitor-warning-does-not-leak bash -c "! grep -q 'FAKE-MONITOR-PW' '$work/stderr'"

: >"$work/pwfile.real"
for user in root ha-user falcon-probe; do
	mosquitto_passwd -b "$work/pwfile.real" "$user" "pw-$user" 2>/dev/null
done
cp "$work/pwfile.real" "$FAKE_STORE/hosts/test-host/mosquitto/pwfile"
printf 'pw-falcon-probe\n' >"$entry"
run_script "$work/mosquitto-activate.sh"
t acl-grants-existing-users bash -c "grep -qx 'user root' '$acl' && grep -qx 'user ha-user' '$acl'"
t acl-omits-monitor-user bash -c "! grep -q falcon-probe '$acl'"

port=18883
cat >"$work/broker.conf" <<CONF
listener $port 127.0.0.1
allow_anonymous false
password_file $mosquitto_pw
acl_file $acl
CONF
mosquitto -c "$work/broker.conf" >"$work/broker.log" 2>&1 &
broker=$!
for _ in $(seq 50); do
	(exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break
	sleep 0.1
done

mqtt() {
	local tool=$1 user=$2
	shift 2
	"$tool" -h 127.0.0.1 -p "$port" -u "$user" -P "pw-$user" "$@"
}
mqtt mosquitto_pub ha-user -q 1 -r -t home/state -m on
t acl-existing-user-reads mqtt mosquitto_sub root -t home/state -C 1 -W 3
t acl-monitor-cannot-read bash -c "! mosquitto_sub -h 127.0.0.1 -p $port -u falcon-probe -P pw-falcon-probe -t '#' -C 1 -W 2"
mqtt mosquitto_pub falcon-probe -q 1 -r -t home/command -m on || true
t acl-monitor-cannot-write bash -c "! mosquitto_sub -h 127.0.0.1 -p $port -u root -P pw-root -t home/command -C 1 -W 2"

probe() {
	python3 -I - "$PROTOCOL_EXPORTER" "$port" "$1" <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("exporter", sys.argv[1])
exporter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(exporter)
target = {"kind": "mqtt", "host": "127.0.0.1", "port": int(sys.argv[2]),
          "interface": None, "timeout": 3, "credential": "credential"}
print(exporter.run_probe(target, sys.argv[3])[1].__dict__)
PY
}
good=$(probe "$work/mosquitto-monitor")
echo "$good"
t monitor-probe-authenticates grep -Eq "'authenticated': 1" <<<"$good"
mkdir "$work/wrong"
echo 'falcon-probe:wrong' >"$work/wrong/credential"
bad=$(probe "$work/wrong")
echo "$bad"
t monitor-wrong-password-fails-at-auth grep -q "'auth'" <<<"$bad"
t monitor-wrong-password-not-authenticated grep -Eq "'authenticated': 0" <<<"$bad"

# --- 3. users/admin ---
sed \
	-e "s|$PASSAGE/bin/passage|$work/bin/passage|g" \
	-e "s|/var/lib/user-secrets|$work/user-secrets|g" \
	"$ADMIN_SCRIPT" >"$work/admin-activate.sh"
admin_pw="$work/user-secrets/admin-password-hash"

run_script "$work/admin-activate.sh"
t admin-missing-leaves-absent test ! -e "$admin_pw"
t admin-missing-warns grep -q 'passage secret hosts/test-host/users/admin/password-hash not found' "$work/stderr"

# shellcheck disable=SC2016
hash1='$6$FAKESALT1$FAKEHASH1'
# shellcheck disable=SC2016
hash2='$6$FAKESALT2$FAKEHASH2'

printf '%s\n' "$hash1" >"$FAKE_STORE/hosts/test-host/users/admin/password-hash"
run_script "$work/admin-activate.sh"
t admin-provisions-hash eq_file "$admin_pw" "$hash1"
t admin-mode-is-0400 test "$(stat -c %a "$admin_pw")" = 400
t admin-no-warnings-when-present test ! -s "$work/stderr"

touch -d '2001-01-01' "$admin_pw" 2>/dev/null || true
before=$(stat -c %Y "$admin_pw")
run_script "$work/admin-activate.sh"
t admin-unchanged-not-rewritten test "$(stat -c %Y "$admin_pw")" = "$before"

printf '%s\n' "$hash2" >"$FAKE_STORE/hosts/test-host/users/admin/password-hash"
run_script "$work/admin-activate.sh"
t admin-rotation-rewrites eq_file "$admin_pw" "$hash2"

rm "$FAKE_STORE/hosts/test-host/users/admin/password-hash"
run_script "$work/admin-activate.sh"
t admin-missing-preserves-existing eq_file "$admin_pw" "$hash2"
t admin-warning-does-not-leak bash -c "! grep -q 'FAKEHASH' '$work/stderr'"

exit "$fail"
