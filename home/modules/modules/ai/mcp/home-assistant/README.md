# Home Assistant MCP (read-only)

Wraps `packages/mcp-home-assistant`, a stdio MCP server that only issues REST
GETs plus `POST /api/template` (template rendering cannot call services).

Chosen over HA's built-in MCP server (Assist-exposed entities only, and its
tools include device control) and community servers (service calls included),
because read-only is enforced by the code rather than by token scope: HA has no
read-only token role.

Setup, once:

1. Create a non-admin HA user for agents and a long-lived access token for it.
2. `passage insert apis/home-assistant/<user>/token`.
3. Enable `roles.ai.tools.mcp.home-assistant` with `url` set. The server is
   registered disabled by default; enable it per agent when needed.

Tools: `ha_overview`, `ha_list_entities`, `ha_search_entities`,
`ha_get_state`, `ha_list_areas`, `ha_history`.
