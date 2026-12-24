#!/usr/bin/env bash
# Run the script against a fake niri that records the actions it receives.
script=$1
dir=$(mktemp -d)
cat >"$dir/niri" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
"msg -j workspaces")
    echo '[{"output":"DP-3","name":"5","idx":10},{"output":"DP-2","name":"7","idx":1},{"output":"DP-2","name":"10","idx":4}]'
    ;;
"msg -j focused-output") echo '{"name":"DP-3"}' ;;
*) echo "${*:3}" >>"$ACTIONS" ;;
esac
FAKE
sed -i "1s|.*|#!$BASH|" "$dir/niri"
chmod +x "$dir/niri"
export PATH="$dir:$PATH" ACTIONS="$dir/actions"

bash -euo pipefail "$script" DP-2 10
diff "$ACTIONS" - <<'WANT'
focus-monitor DP-2
focus-workspace 4
focus-monitor DP-3
WANT

# A disconnected output must leave the desktop alone.
rm "$ACTIONS"
bash -euo pipefail "$script" HDMI-1 10
test ! -e "$ACTIONS"
