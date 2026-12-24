---
area: agents-mcp
status: accepted
date: 2026-12-23
---

# Custom read-only Home Assistant MCP server

Agent access to Home Assistant is provided by a custom stdio MCP server
(`packages/mcp-home-assistant`) that only issues REST `GET` requests plus
`POST /api/template`, because Home Assistant has no read-only access-token role.
Read-only safety is therefore enforced in server code rather than relying on
token scope; `POST /api/template` only renders Jinja templates and cannot call
services.

## Considered Options

- **Home Assistant built-in MCP server** — exposes only Assist-exposed entities
  and includes device-control tools.
- **Community Home Assistant MCP servers** — expose service-call endpoints that
  allow state mutation and device actuation.

## Consequences

- Agents can safely inspect entities, areas, states, and history using a
  non-admin long-lived token, but cannot actuate devices through this server.
- The server is registered disabled by default in `modules.ai.registry.mcpServers`
  and enabled per agent only where needed.
