---
area: agents-mcp
status: accepted
date: 2026-12-23
---

# Neutral AI agent registry for skills and MCP servers

Skill and MCP server providers register once in a neutral Home Manager registry
(`modules.ai.registry`), and each AI agent module registers its own discovery
root or renders its own MCP schema via `resolveMcp`, without any cross-module
`enable` reads. This removes duplicated target lists across 20+ providers,
enforces clean disablement, and keeps secrets out of the Nix store by storing
only environment variable names (`env`) on MCP definitions.

## Considered Options

- **Hardcoded per-agent links in each provider** — caused three separate copies
  of the target list, inconsistent `enable` gating (Pi and OpenCode were
  unconditional in 20 providers), and per-agent path bugs (`skill-tmux` linked
  the plugin root for Pi/OpenCode instead of the nested `SKILL.md` directory).
- **Compatibility symlink from legacy `opencode/skill` to `opencode/skills`** —
  dual installation or shimming would double every skill visible to OpenCode.
- **Storing secret values in MCP definitions** — leaks credentials into the
  world-readable Nix store.

## Consequences

- **Loader-specific layouts are target/source flags**: targets can set
  `recursive = true` (real directory of per-file symlinks for loaders like Zaly
  that skip symlinked directories) or `directoryLinks = true` (single directory
  link for loaders like Codex that skip symlinked `SKILL.md` files).
- **Strict compatibility and collision checks**: OpenCode uses plural
  `opencode/skills` gated on `agents.opencode.enable`, Pi links are gated on
  `agents.pi.enable`, and duplicate registrations to the same absolute slot fail
  evaluation with an assertion naming both providers.
- **Registry-driven scanning**: `skillspector` derives its scan roots from
  `modules.ai.registry.roots` rather than a hardcoded list; Home Manager does
  not write `.codex/skills`.
- **Shared-discovery overlap is accepted**: OpenCode also reads
  `~/.claude/skills` and `~/.agents/skills`, resolving duplicates by its
  documented precedence without extra deduplication logic.
- **Sweep registration required**: every agent and skill-provider module must be
  listed in `checks/module-independence-sweep.nix` so isolated evaluation
  imports `ai/registry`.
