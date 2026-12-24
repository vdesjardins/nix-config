# ADR Template and Conventions

Architectural Decision Records (ADRs) live in one global folder (`docs/adr/`)
using sequential numbering: `0001-short-slug.md`, `0002-short-slug.md`, and so
on. Scan `docs/adr/` for the highest existing number and increment by one.

## When to Write an ADR

Write an ADR only when **all three** hold:

1. **Hard to reverse:** changing direction later carries real cost.
2. **Surprising without context:** a future reader will ask why it was built
   this way.
3. **Real trade-off:** genuine alternatives existed and one was chosen for
   specific reasons.

If any criterion is missing, skip the ADR. Imperative "how" rules belong in
`.agents/skills/<area>/SKILL.md` (which link here for the "why"); runbooks,
research, and point-in-time history belong in the Obsidian vault.

## Areas

Every ADR names its `area` in frontmatter using lowercase kebab-case matching
`.agents/skills/<area>/` when applicable:

- `modules` — Home Manager / NixOS module structure and independence
- `nix-style` — Nix packaging, flake inputs, overlays, formatting
- `testing` — flake checks, module assertions, test harnesses
- `agents-mcp` — AI agent registry, skills, SkillSpector, MCP servers
- `desktop` — window managers, keybindings, terminal/browser tooling
- `falcon` — `falcon` host services, observability, secrets, networking
- `automation` — release updaters, CI workflows, scheduled tasks

Introduce a new area name only when a distinct subsystem emerges.

## Superseding a Decision

Code is the source of truth for *what* exists; an ADR records *why*. When a
decision changes, write a new ADR listing the previous approach under
**Considered Options** ("we did X and dropped it because..."), update any skill
links, and delete the obsolete ADR (Git retains history).

## Template

Copy everything below the line into `docs/adr/NNNN-short-slug.md`:

---

```markdown
---
area: <area>
status: accepted
date: YYYY-MM-DD
---

# Short title of the decision

1-3 sentences stating the context, what was decided, and why.

## Considered Options

<!-- Optional: include only when rejected alternatives are worth remembering. -->

- **Option A** — why rejected.
- **Option B** — why rejected.

## Consequences

<!-- Optional: include only when non-obvious downstream effects must be called out. -->
```
