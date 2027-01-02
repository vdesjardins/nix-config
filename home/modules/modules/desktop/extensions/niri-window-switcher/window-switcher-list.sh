#!/usr/bin/env bash
# Emit Niri windows as Switchblade picker items (JSON array) ordered with
# unfocused MRU/urgent windows first and the currently focused window last.
set -euo pipefail

windows=$(niri msg --json windows)
workspaces=$(niri msg --json workspaces)

jq -n --argjson windows "$windows" --argjson workspaces "$workspaces" '
  def clean:
    if type == "string" then
      gsub("^\\s+|\\s+$"; "")
    else
      ""
    end;

  ($workspaces | map({key: (.id | tostring), value: .}) | from_entries) as $ws_by_id
  | $windows
  | sort_by([
      (if .is_focused then 1 else 0 end),
      (if .is_urgent then 0 else 1 end),
      -(.focus_timestamp.secs // -1),
      -(.focus_timestamp.nanos // -1),
      .id
    ])
  | map(
      ($ws_by_id[(.workspace_id // "" | tostring)] // null) as $ws
      | (.title | clean) as $raw_title
      | (.app_id | clean) as $app_id
      | (if $raw_title != "" then $raw_title
         elif $app_id != "" then $app_id
         else "Window \(.id)"
         end) as $title
      | (if $ws != null then
           (($ws.name | clean) as $n | if $n != "" then $n else ($ws.idx | tostring) end)
         else
           ""
         end) as $ws_label
      | (if $ws != null then ($ws.output | clean) else "" end) as $output
      | ([
           (if $ws_label != "" then "WS \($ws_label)" else empty end),
           (if $output != "" then $output else empty end),
           (if .is_urgent then "urgent" else empty end),
           (if .is_focused then "current" else empty end)
         ] | join(" · ")) as $accessory
      | ([
           $app_id,
           $ws_label,
           $output,
           (if .is_floating then "floating" else empty end),
           (if .is_urgent then "urgent" else empty end)
         ] | map(select(. != "")) | unique) as $keywords
      | {
          id: (.id | tostring),
          title: $title,
          subtitle: (if $app_id != "" and $app_id != $title then $app_id else "" end),
          icon: "macwindow",
          accessory: $accessory,
          keywords: $keywords,
          action_title: "Focus Window"
        }
    )
'
