#!/usr/bin/env bash
# Send UniFi gateway log shapes through Alloy into a real VictoriaLogs and
# assert the stored labels and fields. Usage: unifi-ingest.sh CONFIG_DIR
set -euo pipefail

victoria-logs -httpListenAddr=127.0.0.1:9428 -storageDataPath="$TMPDIR/vl" \
	>vl.log 2>&1 &
vl=$!
alloy run --stability.level=experimental --disable-reporting \
	--storage.path="$TMPDIR/alloy" --server.http.listen-addr=127.0.0.1:12398 \
	"$1" >alloy.log 2>&1 &
al=$!
trap 'kill $al $vl 2>/dev/null || true' EXIT

for url in 127.0.0.1:12398/-/ready 127.0.0.1:9428/health; do
	for _ in $(seq 1 30); do
		curl -sf "$url" >/dev/null && break
		sleep 1
	done
done

# Sample shapes follow published UniFi CEF and netfilter output.
send() { printf '%s' "$1" >/dev/udp/127.0.0.1/10518; }
send '<14>Dec 11 11:49:35 gw CEF:0|Ubiquiti|UniFi Network|11.0.104|203|Blocked by Firewall|4|UNIFIcategory=Security UNIFIhost=gw proto=TCP src=192.0.2.10 dst=198.51.100.5 spt=4000 dpt=443 UNIFIpolicyName=Block IoT to LAN act=blocked msg=A client was blocked'
send '<4>Dec 12 11:00:00 gw kernel: [WAN_LOCAL-D-2000] DESCR="Drop invalid inbound" IN=eth4 OUT= SRC=203.0.113.10 DST=198.51.100.5 LEN=40 PROTO=TCP SPT=5555 DPT=22'
send '<30>Dec 12 11:00:01 gw dnsmasq-dhcp[123]: DHCPACK(br0) 192.0.2.20 02:00:5e:00:53:01 printer'
send 'CEF:0|Ubiquiti|UniFi Network|11.0.104|400|WiFi Client Connected|1|UNIFIcategory=Monitoring UNIFIclientMac=02:00:5e:00:53:02'

rows=
for _ in $(seq 1 30); do
	rows=$(curl -sf 127.0.0.1:9428/select/logsql/query -d 'query=job:="syslog-unifi"')
	[ "$(grep -c . <<<"$rows")" -ge 4 ] && break
	sleep 1
done

expect() {
	jq -se "any(.[]; $1)" <<<"$rows" >/dev/null || {
		echo "no row matches: $1"
		echo "$rows"
		cat alloy.log
		exit 1
	}
}
expect '.log_type == "activity" and .host == "ucg-max" and .vendor == "ubiquiti"
  and .unifi_event_id == "203" and .unifi_event_name == "Blocked by Firewall"
  and .unifi_category == "Security" and .unifi_policy == "Block IoT to LAN"
  and .src_ip == "192.0.2.10" and .dst_port == "443" and .action == "blocked"'
expect '.log_type == "firewall" and .action == "drop"
  and .firewall_rule == "WAN_LOCAL-D-2000"
  and .firewall_description == "Drop invalid inbound"
  and .in_interface == "eth4" and (.out_interface // "") == ""
  and .src_ip == "203.0.113.10" and .dst_port == "22"'
expect '(.log_type // "") == "" and (._msg | contains("DHCPACK"))'
expect '.unifi_event_id == "400" and .unifi_client_mac == "02:00:5e:00:53:02"'
