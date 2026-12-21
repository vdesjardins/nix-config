# Adding MCP Servers

Follow the [package](NIX_PACKAGE_BOOTSTRAP.md) and
[Home Manager](HM_MODULE_BOOTSTRAP.md) guides for packaging and module structure.
Prefer a packaged server from existing inputs when available; a remote server
may not need a package at all.

## Repository Wiring

- Module path: `home/modules/modules/ai/mcp/<name>/default.nix`.
- Option namespace: `modules.ai.mcp.<name>`; guard all wiring with its enable
  option and expose package/settings overrides as appropriate.
- Role: add an option under `roles.ai.tools.mcp.<name>` and assign it to
  `modules.ai.mcp.<name>` in `home/modules/roles/ai/tools.nix`.
- Modules and packages are automatically discovered. Track new files; do not
  add manual imports or update flake inputs just to register them.

Register the server once with `modules.ai.registry.mcpServers`, inside the
module's enable guard. The [AI agent registry](AI_AGENT_REGISTRY.md#mcp-servers)
describes the fields, per-agent overrides and how agents consume them.

## Transport and Defaults

- For stdio, reference installed binaries with `lib.getExe cfg.package` and pass
  arguments in `args`.
- Verify remote transports and authentication against each agent's pinned
  version before extending the registry schema.
- Decide role enable and registry `enabled` separately; preserve intentional
  defaults.
- Do not embed credentials in Nix expressions. List variable names in `env` and
  keep secrets outside the Nix store.

## Validation

Build any new package directly and build the affected Home Manager configuration:

```bash
nix develop -c nix build '.#<package>'
nix develop -c prek run -a
nix develop -c make hm/generate
```

Inspect generated configuration for the intended transports, commands, and
per-agent enable states without printing secrets. A successful build alone does
not test the MCP handshake: smoke-test the server with a supported client when
possible. State which clients or authentication steps remain untested. Never
apply, describe, create, rearrange, or publish VCS changes without permission.

## Examples

- [context7](../home/modules/modules/ai/mcp/context7/default.nix): local stdio
  server wired to multiple agents.
- [tmux-mcp](../home/modules/modules/ai/mcp/tmux-mcp/default.nix): custom arguments.
- [grep-app](../home/modules/modules/ai/mcp/grep-app/default.nix): remote MCP server.
