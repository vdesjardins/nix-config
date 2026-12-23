#!/usr/bin/env bash
# Runs the generated Blackbox Exporter config against loopback fixtures and
# checks success and failure semantics. Arguments: blackbox_exporter, config,
# fixtures.py, python3, curl, output path.
set -euo pipefail
bb=$1 config=$2 fixtures=$3 py=$4 curl=$5 out=$6

"$py" -I "$fixtures" 18080 18081 &
fixture=$!
"$bb" --config.file "$config" --web.listen-address 127.0.0.1:19115 2>bb.log &
exporter=$!
trap 'kill $fixture $exporter 2>/dev/null || true' EXIT

for _ in $(seq 1 100); do
	"$curl" -fs http://127.0.0.1:19115/-/healthy >/dev/null 2>&1 &&
		"$curl" -s -o /dev/null http://127.0.0.1:18080/ok 2>/dev/null &&
		break
	sleep 0.1
done

probe() {
	"$curl" -fs "http://127.0.0.1:19115/probe?module=$1&target=$2" |
		awk '/^probe_success /{print $2}'
}

expect() {
	local name=$1 want=$2 got
	got=$(probe "$3" "$4")
	if [ "$got" != "$want" ]; then
		echo "FAIL $name: probe_success=$got want $want" >&2
		cat bb.log >&2
		exit 1
	fi
	echo "ok $name"
}

expect healthy-body-match 1 fx-ok http://127.0.0.1:18080/ok
expect redirect-is-failure 0 fx-redirect http://127.0.0.1:18080/redirect
expect wrong-body-is-failure 0 fx-wrongbody http://127.0.0.1:18080/wrongbody
expect unauthorized-is-failure 0 fx-unauth http://127.0.0.1:18080/unauth
expect not-found-is-failure 0 fx-ok http://127.0.0.1:18080/missing
expect closed-port-is-failure 0 fx-ok http://127.0.0.1:18099/ok
expect tcp-banner-match 1 fx-banner 127.0.0.1:18081
expect tcp-closed-is-failure 0 fx-banner 127.0.0.1:18098
touch "$out"
