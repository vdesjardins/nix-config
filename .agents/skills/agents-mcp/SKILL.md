---
name: agents-mcp
description: Use when changing AI agent modules, agent skills, MCP servers, the AI registry, or SkillSpector scanning and patches.
---

# Agents, skills and MCP

Follow these ADRs; to change a decision, supersede its ADR:

- [Neutral AI agent registry for skills and MCP servers](../../../docs/adr/0001-neutral-ai-agent-registry.md)
- [Build-time SkillSpector gate and targeted postPatch hardening](../../../docs/adr/0002-build-time-skillspector-and-postpatch.md)
- [Custom read-only Home Assistant MCP server](../../../docs/adr/0003-custom-read-only-home-assistant-mcp.md)
- [Default-deny Obsidian knowledge base MCP with direct agent writes](../../../docs/adr/0004-default-deny-knowledge-base-mcp.md)
- [Dedicated unsynced Atuin database for AI prompt history picker](../../../docs/adr/0005-atuin-ai-prompt-history-picker.md)

## Registry

Declare once in `modules.ai.registry`, inside your enable guard. Write no
per-agent links or entries in a provider.

- Agent target:
  `modules.ai.registry.targets.<agent> = {base = "home"; root = ".<agent>/skills";};`
  (`base = "xdgConfig"` for XDG; `recursive` or `directoryLinks` for loaders
  that need it). Add the agent to `agentModules` in
  `checks/module-independence-sweep.nix`.
- Skill: `modules.ai.registry.skills.<id>.source`, with a unique id. Use
  `layout = "file"` for a single `SKILL.md`. Add the module to
  `skillProviderModules` in the same sweep file.
- Local skill directory: wrap it in `mkSkillSource` from
  `lib/skill-source.nix` with `recursive = true`, so install and pre-commit
  scan the same files.
- MCP server: `modules.ai.registry.mcpServers.<name>` with `command`, `args`
  and `env`, or `transport = "http"` and `url`. `env` holds variable names,
  never values.
- Consumers: an agent module renders `modules.ai.registry.resolveMcp "<agent>"`
  in its own schema. Do not read sibling `modules.ai.agents` settings.

## Telemetry

- Keep prompt text, tool details and tool content out of agent telemetry by
  default.

## MCP modules

- Path `home/modules/modules/ai/mcp/<name>/default.nix`, option
  `modules.ai.mcp.<name>`, role option `roles.ai.tools.mcp.<name>` in
  `home/modules/roles/ai/tools.nix`.
- Decide the role default and the registry `enabled` separately.
- A server that needs a secret gets a launcher around `passage-env`
  (`packages/passage-env`) as its `command`. Never put a secret in
  `home.sessionVariables`, and leave its name out of the registry `env`.
- Verify transports and authentication against each agent's pinned version.
- Inspect generated config without printing secrets, and state which clients
  were not tested.

## SkillSpector

- A `DO_NOT_INSTALL` verdict fails the build. Fix or drop a real risk; do not
  reword a genuinely unsafe operation.
- Patch only false positives, with `--replace-fail` in the package's
  `postPatch`; do not vendor the skill.
- Follow [the patching guide](../../../docs/SKILLSPECTOR_PATCHING.md) to
  inspect findings.
- Do not scan during Home Manager activation.

## Read before changing

Where an agent README describes MCP or skill wiring, the registry rules above
win.

| Area | Rule | Details |
| --- | --- | --- |
| Claude Code | Settings merge into writable files; auth stays unmanaged | [README](../../../home/modules/modules/ai/agents/claude-code/README.md) |
| Codex | `config.toml` stays writable and keeps unmanaged keys | [README](../../../home/modules/modules/ai/agents/codex/README.md) |
| Antigravity | Persist MCP changes through Nix, not `agy mcp add` | [README](../../../home/modules/modules/ai/agents/antigravity/README.md) |
| herdr-app | Removing a Nix field leaves the merged value in live JSON | [README](../../../home/modules/modules/ai/agents/herdr-app/README.md) |
| OpenClaw, Tailscale Services | Loopback only, no Funnel; never `tailscale serve reset` | [README](../../../home/modules/modules/ai/agents/openclaw/README.md) |
| Browse MCP | Do not run `browse install`, or relaunch the user's browser unasked | [README](../../../home/modules/modules/ai/mcp/browse/README.md) |
| Home Assistant MCP | Keep it read-only in code | [README](../../../home/modules/modules/ai/mcp/home-assistant/README.md) |
| Knowledge Base MCP | Default-deny; never expose `journal/` | [README](../../../home/modules/modules/ai/mcp/knowledge-base/README.md) |
| REA | Do not run `rea setup`; the server is unsandboxed | [README](../../../home/modules/modules/ai/mcp/rea/README.md) |
| Skill collections | Do not rewrite upstream skills; declare `requires` in the catalog | [README](../../../home/modules/modules/ai/skills/collections/README.md) |
| Dispatch quota | Match Tokscale rows by provider or group, never order; unmatched is unknown | [Mapping](../../../home/modules/modules/ai/skills/dispatch/tests/TOKSCALE.md) |
| Crit | Keep it bound to loopback | [README](../../../home/modules/modules/ai/tools/crit/README.md) |
