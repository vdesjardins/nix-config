# Knowledge Base MCP (`modules.ai.mcp.knowledge-base`)

Folder-scoped MCP server, sandbox policy, and agent skill for the local
Obsidian Markdown vault (`~/Documents/Obsidian/main`).

## Folder Policy

Access is **default-deny**:

| Folder | MCP Access | Direct Agent Writes | Indexed | Notes |
| --- | --- | --- | --- | --- |
| `notes/` | Read-only | Enabled (`allowDirectWrites = true`) | Yes | Default approved subset (`allowedFolders`) |
| `journal/` | Excluded | Denied | No | Personal daily journals (`privateFolders`) |
| `.obsidian/`, `.git/`, `.trash/` | Excluded | Denied | No | Always skipped by traversal and path validation |
| `templates/`, `attachments/`, vault root | Excluded | Not advertised | No | Not part of `allowedFolders` |

When `allowDirectWrites = true` (default):

- `kb_scope` advertises the absolute paths of `allowedFolders` under
  `writable_paths` so coding agents know where to write new or updated Markdown
  notes directly.
- `modules.ai.tools.sandbox-runtime.filesystem.allowWrite` includes the
  approved folders, while `denyRead` and `denyWrite` block `privateFolders`
  (inert if `sandbox-runtime` is disabled).
- Coding agents (Claude Code, Codex, OpenCode, Antigravity, Pi) already have
  direct filesystem write permissions enabled in their modules and receive the
  bundled `knowledge-base` skill with vault and Android sync hygiene rules.

To expose additional reference folders later, add them to
`modules.ai.mcp.knowledge-base.allowedFolders` (or
`roles.ai.tools.mcp.knowledge-base.allowedFolders`). Nix assertions and the
server itself reject overlapping `allowedFolders` and `privateFolders`, path
traversal (`..`), hidden paths, and symlinks resolving outside an approved
folder.

## Tools

The MCP server exposes four read-only tools:

- `kb_scope`: Active mode, direct-write status and `writable_paths`,
  approved/private folders, indexed note count, and citation format.
- `list_notes`: List approved Markdown notes (optional `folder`, `tag`, `limit`).
- `search_notes`: Full-text, title, heading, and tag search over the index built
  strictly from approved folders.
- `read_note`: Read an approved note by vault-relative path (optional `heading`,
  `start_line`, `end_line`).

## Finding, Writing, and Citing Notes

The bundled `knowledge-base` skill (installed via `modules.ai.registry.skills`)
documents the workflow for agents:

- Find notes with `search_notes` / `list_notes`, then read with `read_note`.
- Write or edit plain `.md` notes directly under `writable_paths` (e.g.
  `~/Documents/Obsidian/main/notes/`) using flat YAML frontmatter,
  `[[wikilinks]]`, one note per concept, and no symlinks or `.gitkeep` files.
- Cite notes using vault-relative paths: `notes/path/to/note.md#Heading`
  (preferred) or `notes/path/to/note.md:L12-L24`.

## Verification

Run the automated Nix module assertions, unit tests, and MCP stdio handshake
checks (which test approved note retrieval and private journal exclusion on an
isolated fixture vault):

```sh
nix develop -c nix build --no-link .#checks.x86_64-linux.module-home-modules-modules-ai-mcp-knowledge-base-assertions
nix develop -c nix build --no-link .#checks.x86_64-linux.module-home-modules-modules-ai-mcp-knowledge-base-check-mcp
```
