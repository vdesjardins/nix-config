#!/usr/bin/env python3
"""Forward Antigravity lifecycle hook events to the local OTLP HTTP relay."""

import json
import os
import socket
import sys
import time
import urllib.request

ENDPOINT = os.environ.get(
    "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT", "http://127.0.0.1:4318/v1/logs"
)


def main() -> None:
    try:
        raw = sys.stdin.read()
        event = json.loads(raw) if raw.strip() else {}
    except Exception:
        event = {}

    now_ns = str(time.time_ns())
    event_name = str(
        event.get("hook_event_name") or event.get("event") or "antigravity.hook"
    )
    tool_name = str(event.get("tool_name") or event.get("tool") or "")
    session_id = str(event.get("session_id") or event.get("conversation_id") or "")

    attrs = [
        {"key": "event.name", "value": {"stringValue": event_name}},
        {"key": "host.name", "value": {"stringValue": socket.gethostname()}},
    ]
    if tool_name:
        attrs.append({"key": "tool.name", "value": {"stringValue": tool_name}})
    if session_id:
        attrs.append({"key": "session.id", "value": {"stringValue": session_id}})

    payload = {
        "resourceLogs": [
            {
                "resource": {
                    "attributes": [
                        {
                            "key": "service.name",
                            "value": {"stringValue": "antigravity"},
                        }
                    ]
                },
                "scopeLogs": [
                    {
                        "scope": {"name": "antigravity.hooks"},
                        "logRecords": [
                            {
                                "timeUnixNano": now_ns,
                                "severityText": "INFO",
                                "body": {
                                    "stringValue": f"{event_name}"
                                    + (f": {tool_name}" if tool_name else "")
                                },
                                "attributes": attrs,
                            }
                        ],
                    }
                ],
            }
        ]
    }

    req = urllib.request.Request(
        ENDPOINT,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=2):
            pass
    except Exception:
        pass


if __name__ == "__main__":
    main()
