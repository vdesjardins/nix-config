#!/usr/bin/env bash
# Usage: snmp-exporter-render-config TEMPLATE OUTPUT AUTH=ENV_VAR...
#
# snmp_exporter's --config.expand-environment-variables skips 'community', so
# each community is set here. yq does the YAML quoting and reads the value from
# the environment, which keeps it out of argv.
template=$1
output=$2
shift 2

expression='.'
for pair in "$@"; do
	auth=${pair%%=*}
	var=${pair#*=}
	if [ -z "${!var:-}" ]; then
		echo "error: $var is unset or empty" >&2
		exit 1
	fi
	expression+=" | .auths.$auth.community = strenv($var)"
	expression+=" | .auths.$auth.community style=\"double\""
done

umask 077
rm -f "$output" "$output.tmp"
yq eval "$expression" "$template" >"$output.tmp"
mv "$output.tmp" "$output"
