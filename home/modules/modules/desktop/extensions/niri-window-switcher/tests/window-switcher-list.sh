#!/usr/bin/env bash
# Test window-switcher-list.sh against a fake niri returning synthetic windows.
set -euo pipefail

script=$1
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

cat >"$dir/niri" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
"msg --json windows")
	cat "$FAKE_WINDOWS"
	;;
"msg --json workspaces")
	cat "$FAKE_WORKSPACES"
	;;
*)
	echo "unexpected niri args: $*" >&2
	exit 1
	;;
esac
FAKE
sed -i "1s|.*|#!$BASH|" "$dir/niri"
chmod +x "$dir/niri"

export PATH="$dir:$PATH"
export FAKE_WINDOWS="$dir/windows.json"
export FAKE_WORKSPACES="$dir/workspaces.json"

cat >"$FAKE_WORKSPACES" <<'JSON'
[
  {"id": 10, "idx": 1, "name": "7", "output": "DP-2"},
  {"id": 20, "idx": 2, "name": null, "output": "DP-3"},
  {"id": 30, "idx": 3, "name": "scratchpad", "output": "DP-3"}
]
JSON

cat >"$FAKE_WINDOWS" <<'JSON'
[
  {
    "id": 1,
    "title": "Currently Focused",
    "app_id": "firefox",
    "workspace_id": 10,
    "is_focused": true,
    "is_floating": false,
    "is_urgent": false,
    "focus_timestamp": {"secs": 999, "nanos": 0}
  },
  {
    "id": 2,
    "title": "Older Terminal",
    "app_id": "com.mitchellh.ghostty",
    "workspace_id": 20,
    "is_focused": false,
    "is_floating": false,
    "is_urgent": false,
    "focus_timestamp": {"secs": 200, "nanos": 10}
  },
  {
    "id": 3,
    "title": "Recent Browser",
    "app_id": "firefox",
    "workspace_id": 10,
    "is_focused": false,
    "is_floating": false,
    "is_urgent": false,
    "focus_timestamp": {"secs": 500, "nanos": 50}
  },
  {
    "id": 4,
    "title": "",
    "app_id": "org.my.quake",
    "workspace_id": 30,
    "is_focused": false,
    "is_floating": true,
    "is_urgent": true,
    "focus_timestamp": null
  },
  {
    "id": 5,
    "title": null,
    "app_id": null,
    "workspace_id": null,
    "is_focused": false,
    "is_floating": false,
    "is_urgent": false,
    "focus_timestamp": null
  }
]
JSON

out=$(bash -euo pipefail "$script")

jq -e '
  length == 5
  and (map(.id) == ["4", "3", "2", "5", "1"])
  and (.[0].title == "org.my.quake")
  and (.[0].subtitle == "")
  and (.[0].accessory == "WS scratchpad · DP-3 · urgent")
  and ((.[0].keywords | index("floating")) != null)
  and ((.[0].keywords | index("urgent")) != null)
  and ((.[0].keywords | index("scratchpad")) != null)
  and ((.[0].keywords | index("DP-3")) != null)
  and (.[0].action_title == "Focus Window")
  and (.[1].title == "Recent Browser")
  and (.[1].subtitle == "firefox")
  and (.[1].accessory == "WS 7 · DP-2")
  and (.[2].accessory == "WS 2 · DP-3")
  and (.[3].title == "Window 5")
  and (.[3].subtitle == "")
  and (.[3].accessory == "")
  and (.[4].title == "Currently Focused")
  and (.[4].accessory == "WS 7 · DP-2 · current")
' <<<"$out" >/dev/null

# New windows appear on the next run.
jq '. + [{
  "id": 6,
  "title": "Fresh Window",
  "app_id": "vesktop",
  "workspace_id": 20,
  "is_focused": false,
  "is_floating": false,
  "is_urgent": false,
  "focus_timestamp": {"secs": 600, "nanos": 0}
}]' "$FAKE_WINDOWS" >"$FAKE_WINDOWS.next"
mv "$FAKE_WINDOWS.next" "$FAKE_WINDOWS"

out2=$(bash -euo pipefail "$script")
jq -e 'length == 6 and .[1].id == "6" and .[1].title == "Fresh Window"' <<<"$out2" >/dev/null

# Empty window list yields an empty JSON array.
echo '[]' >"$FAKE_WINDOWS"
out3=$(bash -euo pipefail "$script")
jq -e '. == []' <<<"$out3" >/dev/null
