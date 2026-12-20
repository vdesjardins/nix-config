#!/usr/bin/env bash
set -euo pipefail

host="${SMARTD_HOSTNAME:-$(hostname)}"
device="${SMARTD_DEVICESTRING:-${SMARTD_DEVICE:-unknown device}}"
fail_type="${SMARTD_FAILTYPE:-unknown}"
subject="${SMARTD_SUBJECT:-SMART error (${fail_type}) detected on host: ${host}}"
message="${SMARTD_MESSAGE:-SMART warning reported by smartd}"
full_message="${SMARTD_FULLMESSAGE:-${message}}"

logger_bin="${SMARTD_LOGGER_BIN:-logger}"
wall_bin="${SMARTD_WALL_BIN:-wall}"
dbus_send_bin="${SMARTD_DBUS_SEND_BIN:-dbus-send}"
curl_bin="${SMARTD_CURL_BIN:-curl}"

"$logger_bin" -t smartd-alert -p daemon.crit \
	"host=${host} device=${device} type=${fail_type} message=${message}" || true

if [ "${SMARTD_NOTIFY_WALL:-1}" = "1" ]; then
	printf 'Problem detected with disk: %s\nWarning message from smartd:\n\n%s\n' \
		"$device" "$message" | "$wall_bin" 2>/dev/null || true
fi

if [ "${SMARTD_NOTIFY_DBUS:-0}" = "1" ]; then
	dbus_rc=0
	dbus_err="$("$dbus_send_bin" --system \
		/ net.nuetzlich.SystemNotifications.Notify \
		"string:SMART alert on ${host}: ${device}" \
		"string:${message}" 2>&1)" || dbus_rc=$?
	if [ "$dbus_rc" -ne 0 ]; then
		"$logger_bin" -t smartd-alert -p daemon.warning \
			"dbus-send desktop notification failed for ${device} (rc=${dbus_rc}): ${dbus_err}" || true
	fi
fi

env_file="${SMARTD_DISCORD_WEBHOOK_ENV_FILE:-}"
if [ -n "$env_file" ] && [ -r "$env_file" ]; then
	webhook="$(sed -n 's/^DISCORD_WEBHOOK=//p' "$env_file" | head -n 1 | tr -d '\r')"
	webhook="${webhook#\"}"
	webhook="${webhook%\"}"
	webhook="${webhook#\'}"
	webhook="${webhook%\'}"

	if [ -n "$webhook" ]; then
		# shellcheck disable=SC2016
		content="$(printf '**SMART Alert on `%s` (`%s`)**\n- **Type:** %s\n- **Subject:** %s\n```\n%s\n```' \
			"$host" "$device" "$fail_type" "$subject" "$full_message")"
		payload="$(jq -nc --arg content "$content" '{content: $content}')"
		curl_rc=0
		"$curl_bin" -sfS -m 10 --retry 2 \
			-X POST -H 'Content-Type: application/json' \
			-d "$payload" "$webhook" >/dev/null 2>&1 || curl_rc=$?
		if [ "$curl_rc" -ne 0 ]; then
			"$logger_bin" -t smartd-alert -p daemon.warning \
				"Discord webhook notification failed for ${device} (rc=${curl_rc})" || true
		fi
	fi
fi
