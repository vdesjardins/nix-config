---
area: agents-mcp
status: accepted
date: 2026-12-23
---

# Default-deny Obsidian knowledge base MCP with direct agent writes

The Knowledge Base MCP server (`modules.ai.mcp.knowledge-base`) enforces a
default-deny folder policy over the Obsidian vault (`notes/` approved,
`journal/` and `.obsidian`/`.git`/`.trash` excluded) and exposes only read-only
MCP tools (`kb_scope`, `list_notes`, `search_notes`, `read_note`). Writes to
approved folders happen through agents' native filesystem tools, coordinated via
`allowDirectWrites` (`kb_scope`'s `writable_paths`) and `sandbox-runtime`
filesystem rules.

## Considered Options

- **Exposing the entire vault to MCP** — leaks personal daily journals and
  templates into search indexes and agent context.
- **Adding write/edit tools to the MCP server** — duplicates native coding-agent
  file editing tools and bypasses standard diff/review workflows.

## Consequences

- Both Nix evaluation assertions and runtime path validation reject overlapping
  `allowedFolders` and `privateFolders`, path traversal (`..`), hidden paths,
  and symlinks resolving outside an approved folder.
- When `allowDirectWrites = true`, `sandbox-runtime` receives `allowWrite` for
  approved folders and `denyRead`/`denyWrite` for private folders (inert when
  `sandbox-runtime` is disabled).
