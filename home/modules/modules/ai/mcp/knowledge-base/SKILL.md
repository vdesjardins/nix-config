---
name: knowledge-base
description: Use when searching, reading, citing, or creating/editing reference notes in the user's Obsidian knowledge base. Enforces scoped access to approved folders (notes/) and keeps private journals (journal/) excluded.
---

# Knowledge Base

Use the `knowledge-base` MCP server for searching, listing, and reading notes,
and use your native file-editing tools for direct Markdown writes inside the
approved folders.

## Access Scope and Privacy Rules

- **MCP server:** Read-only (`kb_scope`, `list_notes`, `search_notes`,
  `read_note`).
- **Approved folders (default):** `notes/` — readable via MCP and directly
  writable on disk by coding agents (check `kb_scope` → `writable_paths` for
  the exact filesystem paths, by default `~/Documents/Obsidian/main/notes`).
- **Private folders (strictly excluded):** `journal/` (personal daily
  journals), `.obsidian/`, `.git/`, `.trash/`, and `templates/`. Never read,
  search, create, edit, or delete files inside private or hidden folders.

## How to Find a Note

1. **Check active scope** (when unsure of paths or approved folders):
   - Call `kb_scope` to inspect `allowed_folders`, `writable_paths`,
     `private_folders`, and `indexed_note_count`.
2. **Search first**:
   - Call `search_notes` with a concise `query` (and optional `folder` or `tag`
     filter).
   - Inspect returned `path`, `title`, `citation`, and `snippets`.
3. **Browse when exploring a topic**:
   - Call `list_notes` with optional `folder` (for example `notes/projects`) or
     `tag` to discover note titles and headings.
4. **Read the relevant section**:
   - Call `read_note` with the exact vault-relative `path`.
   - Prefer `heading` or `start_line`/`end_line` for large notes to keep context
     focused.

## Vault Note Format

Follow these conventions for every note created or updated in `notes/`:

- **One note per concept:** keep each file atomic — one concept, runbook,
  reference topic, or historical record. Split multi-topic documents into
  separate linked notes instead of writing monoliths.

- **Flat YAML frontmatter:** start each note with simple key/value or list
  frontmatter (avoid nested maps so both Obsidian Properties and the
  `knowledge-base` MCP parser index every field):

  ```yaml
  ---
  title: Short Human Title
  type: concept # concept | runbook | reference | history
  tags:
    - topic-tag
  aliases: [] # optional
  source: repo-or-system # optional
  updated: YYYY-MM-DD
  ---
  ```

- **Wikilinks:** cross-reference related notes with Obsidian wikilinks
  (`[[Other Note]]`, `[[Other Note#Heading]]`, `[[Other Note|display text]]`).
  Use descriptive, stable filenames so wikilinks stay readable across folders.

- **Scope:** store cross-project knowledge, runbooks, research, and
  point-in-time history/audits in the vault. Keep repo-specific architectural
  decisions (`docs/adr/`) and imperative coding rules (`AGENTS.md`,
  `.agents/skills/`) in their repositories.

## How to Create or Edit a Note (Direct File Writes)

When asked to generate, update, or organize knowledge base notes:

1. Call `kb_scope` to confirm `direct_writes_enabled` is `true` and get the
   exact `writable_paths` (e.g., `~/Documents/Obsidian/main/notes`).
2. Write or edit plain `.md` files only inside `writable_paths` using your
   normal file-writing tools, following the **Vault Note Format** above.
3. Follow Android sync hygiene:
   - Never create symlinks or `.gitkeep` files inside the vault (the Android
     Obsidian Git plugin fails on symlinks and flags `.gitkeep`).
   - Do not commit or push vault Git changes unless explicitly asked, so edits
     can be reviewed before syncing to Android.

## How to Cite a Note

Every claim grounded in the knowledge base must cite the source note using the
vault-relative path returned by `search_notes` or `read_note`:

- **Whole note:** `` `notes/path/to/note.md` ``
- **Specific section (preferred):** `` `notes/path/to/note.md#Heading` ``
- **Specific line or range:** `` `notes/path/to/note.md:L12` `` or
  `` `notes/path/to/note.md:L12-L24` ``

When summarizing multiple notes, cite each note inline next to the fact it
supports. Never fabricate a path, heading, or quote that was not returned by
`read_note` or `search_notes`.
