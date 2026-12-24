"""Exercise the stdio MCP handshake without a target binary or a model."""

import json
import subprocess
import sys

requests = [
    {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "nix-smoke-test", "version": "1"},
        },
    },
    {"jsonrpc": "2.0", "method": "notifications/initialized"},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
]
result = subprocess.run(
    [sys.argv[1], "mcp"],
    input="".join(json.dumps(request) + "\n" for request in requests),
    text=True,
    capture_output=True,
    timeout=60,
    check=True,
)
responses = {
    response["id"]: response
    for line in result.stdout.splitlines()
    if (response := json.loads(line)).get("id") is not None
}
server = responses[1]["result"]["serverInfo"]
assert server["name"] == "rea", server
assert server["version"] == sys.argv[2], server
names = {tool["name"] for tool in responses[2]["result"]["tools"]}
assert {"open_binary", "analyze_function"} <= names, names
print("REA MCP initialization and tool discovery passed")
