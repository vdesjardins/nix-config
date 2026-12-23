"""Drive the read-only Home Assistant MCP server against a mock REST API."""

import json
import os
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

seen = []
ENTITIES = [
    {
        "entity_id": "light.kitchen",
        "name": "Kitchen",
        "state": "on",
        "area": "Kitchen",
        "device": "Kitchen lamp",
        "device_id": "d1",
    },
    {
        "entity_id": "sensor.attic_temp",
        "name": "Attic",
        "state": "12",
        "area": None,
        "device": None,
        "device_id": None,
    },
]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body, code=200):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def route(self, method):
        seen.append(
            (method, self.path.split("?")[0], self.headers.get("Authorization"))
        )
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length)) if length else {}
        path = self.path.split("?")[0]
        if path == "/api/config":
            self.reply(
                {
                    "version": "2026.12.2",
                    "location_name": "Home",
                    "components": ["light"],
                }
            )
        elif path == "/api/template":
            if "areas()" in body["template"]:
                self.reply(
                    [
                        {
                            "id": "kitchen",
                            "name": "Kitchen",
                            "entities": ["light.kitchen"],
                            "devices": ["d1"],
                        }
                    ]
                )
            else:
                self.reply(ENTITIES)
        elif path == "/api/states/light.kitchen":
            self.reply(
                {
                    "entity_id": "light.kitchen",
                    "state": "on",
                    "attributes": {"brightness": 200},
                }
            )
        elif path.startswith("/api/history/period/"):
            self.reply([[{"state": "on"}]])
        else:
            self.reply({"message": "nope"}, 404)

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")


httpd = HTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=httpd.serve_forever, daemon=True).start()


def call(name, arguments=None):
    key = name + json.dumps(arguments or {}, sort_keys=True)
    return {
        "jsonrpc": "2.0",
        "id": key,
        "method": "tools/call",
        "params": {"name": name, "arguments": arguments or {}},
    }


requests = [
    {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "t", "version": "1"},
        },
    },
    {"jsonrpc": "2.0", "method": "notifications/initialized"},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
    call("ha_overview"),
    call("ha_list_entities", {"domain": "light"}),
    call("ha_list_entities", {"area": "kitchen"}),
    call("ha_search_entities", {"query": "lamp kitchen"}),
    call("ha_search_entities", {"query": "nomatch"}),
    call("ha_search_entities", {"query": " "}),
    call("ha_get_state", {"entity_id": "light.kitchen"}),
    call("ha_list_areas"),
    call("ha_history", {"entity_id": "light.kitchen", "hours": 2}),
    call("ha_get_state", {"entity_id": "light.missing"}),
    call("ha_call_service", {}),
]
env = dict(
    os.environ,
    HASS_URL=f"http://127.0.0.1:{httpd.server_port}",
    HASS_TOKEN="secret-token",
)
result = subprocess.run(
    [sys.argv[1]],
    input="".join(json.dumps(r) + "\n" for r in requests),
    text=True,
    capture_output=True,
    timeout=30,
    check=True,
    env=env,
)
out = [json.loads(line) for line in result.stdout.splitlines()]
byid = {r["id"]: r for r in out}
tools = {t["name"] for t in byid[2]["result"]["tools"]}
assert tools == {
    "ha_overview",
    "ha_list_entities",
    "ha_search_entities",
    "ha_get_state",
    "ha_list_areas",
    "ha_history",
}, tools


def text(name, arguments=None):
    return byid[call(name, arguments)["id"]]["result"]


assert "2026.12.2" in text("ha_overview")["content"][0]["text"]
assert (
    text("ha_list_entities", {"domain": "light"})["content"][0]["text"].count(
        "light.kitchen"
    )
    == 1
)
assert (
    "sensor.attic_temp"
    not in text("ha_list_entities", {"area": "kitchen"})["content"][0]["text"]
)
assert (
    "brightness"
    in text("ha_get_state", {"entity_id": "light.kitchen"})["content"][0]["text"]
)
assert text("ha_get_state", {"entity_id": "light.missing"})["isError"]
assert text("ha_call_service")["isError"]
assert all(
    method == "GET" or (method == "POST" and path == "/api/template")
    for method, path, _ in seen
), seen
assert all(auth == "Bearer secret-token" for *_, auth in seen), seen
assert not any("/api/services" in path for _, path, _ in seen), seen
print("Home Assistant MCP read-only handshake passed")
