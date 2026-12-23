"""Read-only Home Assistant MCP server (stdio).

Only HTTP GET requests and template rendering (POST /api/template, which cannot
call services) are issued, so a token held by this process cannot be used to
change anything through it. Configure with HASS_URL and HASS_TOKEN.
"""

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import UTC, datetime, timedelta

PROTOCOL_VERSION = "2025-06-18"
MAX_ENTITIES = 500
MAX_HISTORY_HOURS = 168

ENTITY_TEMPLATE = (
    "{% set ns = namespace(r=[]) %}"
    "{% for s in states %}"
    "{% set ns.r = ns.r + [{"
    "'entity_id': s.entity_id, 'name': s.name, 'state': s.state, "
    "'area': area_name(s.entity_id), "
    "'device': device_attr(s.entity_id, 'name'), "
    "'device_id': device_id(s.entity_id)}] %}"
    "{% endfor %}{{ ns.r | tojson }}"
)
AREA_TEMPLATE = (
    "{% set ns = namespace(r=[]) %}"
    "{% for a in areas() %}"
    "{% set ns.r = ns.r + [{'id': a, 'name': area_name(a), "
    "'floor': floor_name(floor_id(a)), "
    "'entities': area_entities(a), 'devices': area_devices(a)}] %}"
    "{% endfor %}{{ ns.r | tojson }}"
)

TOOLS = [
    {
        "name": "ha_overview",
        "description": "Home Assistant version, location, time zone, unit system and loaded components.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "ha_list_entities",
        "description": "List entities with state, area and device. Filter by domain (e.g. light), area name, or a case-insensitive text match on entity id or name.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "domain": {"type": "string"},
                "area": {"type": "string"},
                "search": {"type": "string"},
                "limit": {"type": "integer", "minimum": 1, "maximum": MAX_ENTITIES},
            },
        },
    },
    {
        "name": "ha_search_entities",
        "description": "Search entities by free text. Every whitespace-separated term must match the entity id, name, area or device (case-insensitive); entity id and name matches rank first.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "query": {"type": "string"},
                "limit": {"type": "integer", "minimum": 1, "maximum": MAX_ENTITIES},
            },
            "required": ["query"],
        },
    },
    {
        "name": "ha_get_state",
        "description": "Full state and attributes of one entity.",
        "inputSchema": {
            "type": "object",
            "properties": {"entity_id": {"type": "string"}},
            "required": ["entity_id"],
        },
    },
    {
        "name": "ha_list_areas",
        "description": "Areas with their floor, entity ids and device ids.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "ha_history",
        "description": "State changes of one entity over the last N hours (default 24, maximum 168).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "entity_id": {"type": "string"},
                "hours": {
                    "type": "integer",
                    "minimum": 1,
                    "maximum": MAX_HISTORY_HOURS,
                },
            },
            "required": ["entity_id"],
        },
    },
]


class HomeAssistantError(Exception):
    pass


def request(method, path, body=None):
    base = os.environ.get("HASS_URL", "").rstrip("/")
    token = os.environ.get("HASS_TOKEN", "")
    if not base or not token or token == "not-set":
        raise HomeAssistantError("HASS_URL and HASS_TOKEN must be set")
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(
        base + path,
        data=data,
        method=method,
        headers={
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read().decode()
    except urllib.error.HTTPError as err:
        raise HomeAssistantError(
            f"Home Assistant returned HTTP {err.code} for {path}"
        ) from err
    except urllib.error.URLError as err:
        raise HomeAssistantError(f"cannot reach Home Assistant: {err.reason}") from err
    return raw


def get_json(path):
    return json.loads(request("GET", path))


def render(template):
    return json.loads(request("POST", "/api/template", {"template": template}))


def ha_overview(_args):
    config = get_json("/api/config")
    keys = [
        "version",
        "location_name",
        "time_zone",
        "unit_system",
        "state",
        "components",
    ]
    return {key: config.get(key) for key in keys}


def ha_list_entities(args):
    domain = args.get("domain")
    area = (args.get("area") or "").lower()
    search = (args.get("search") or "").lower()
    limit = min(int(args.get("limit") or 200), MAX_ENTITIES)
    matches = []
    for entity in render(ENTITY_TEMPLATE):
        if domain and not entity["entity_id"].startswith(domain + "."):
            continue
        if area and (entity["area"] or "").lower() != area:
            continue
        if (
            search
            and search
            not in (entity["entity_id"] + " " + (entity["name"] or "")).lower()
        ):
            continue
        matches.append(entity)
    return {"total": len(matches), "entities": matches[:limit]}


def ha_search_entities(args):
    terms = (args.get("query") or "").lower().split()
    if not terms:
        raise ValueError("query must not be empty")
    limit = min(int(args.get("limit") or 50), MAX_ENTITIES)
    ranked = []
    for entity in render(ENTITY_TEMPLATE):
        primary = (entity["entity_id"] + " " + (entity["name"] or "")).lower()
        secondary = ((entity["area"] or "") + " " + (entity["device"] or "")).lower()
        if all(term in primary or term in secondary for term in terms):
            score = sum(term in primary for term in terms)
            ranked.append((-score, entity["entity_id"], entity))
    ranked.sort(key=lambda item: item[:2])
    return {"total": len(ranked), "entities": [item[2] for item in ranked[:limit]]}


def ha_get_state(args):
    entity_id = args.get("entity_id", "")
    return get_json("/api/states/" + urllib.parse.quote(entity_id, safe="._"))


def ha_list_areas(_args):
    return render(AREA_TEMPLATE)


def ha_history(args):
    entity_id = args.get("entity_id", "")
    hours = min(int(args.get("hours") or 24), MAX_HISTORY_HOURS)
    start = datetime.now(UTC) - timedelta(hours=hours)
    query = urllib.parse.urlencode(
        {"filter_entity_id": entity_id, "minimal_response": "", "no_attributes": ""}
    )
    path = "/api/history/period/" + urllib.parse.quote(start.isoformat()) + "?" + query
    return get_json(path)


HANDLERS = {
    "ha_overview": ha_overview,
    "ha_list_entities": ha_list_entities,
    "ha_search_entities": ha_search_entities,
    "ha_get_state": ha_get_state,
    "ha_list_areas": ha_list_areas,
    "ha_history": ha_history,
}


def call_tool(params):
    handler = HANDLERS.get(params.get("name"))
    if handler is None:
        return {"isError": True, "content": [{"type": "text", "text": "unknown tool"}]}
    try:
        result = handler(params.get("arguments") or {})
    except (HomeAssistantError, ValueError, KeyError, TypeError) as err:
        return {"isError": True, "content": [{"type": "text", "text": str(err)}]}
    return {"content": [{"type": "text", "text": json.dumps(result, indent=1)}]}


def handle(message):
    method = message.get("method")
    if method == "initialize":
        return {
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "home-assistant-readonly", "version": "1.0.0"},
        }
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "tools/call":
        return call_tool(message.get("params") or {})
    if method == "ping":
        return {}
    raise LookupError(method)


def main():
    for line in sys.stdin:
        if not line.strip():
            continue
        message = json.loads(line)
        if "id" not in message:
            continue
        reply = {"jsonrpc": "2.0", "id": message["id"]}
        try:
            reply["result"] = handle(message)
        except LookupError:
            reply["error"] = {"code": -32601, "message": "method not found"}
        sys.stdout.write(json.dumps(reply) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
