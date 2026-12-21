# Leaf on host v

Home Manager installs Leaf v0.22.1, its shell completions and its seven upstream
skills. It validates the generated TOML with `leaf config check`. The bundled
reader, Git, diff, PR, plan review and whiteboard are available on a fresh
installation. When a browser package is registered via `browserPackage` (as
`modules.shell.tools.terminal-browser` does on `v`), Leaf is wrapped with it on
`PATH` and `[reader] pdf` and `html` default to `"browser"` (override via
`modules.shell.tools.leaf.reader.{pdf,html}`).

## Rex palette

The generated Rex configuration loads the upstream plugin, including
**Leaf: Open Browser** (`leaf_browser`). On a read-only
configuration, **Open** appears at idle and ordinary state-write failures are
silent. When a document opens, the failed write prevents Leaf from requesting
a palette reload, so **Ask Agent About Selection** can stay hidden until Rex
reloads for another reason.

Home Manager installs a writable runtime copy under
`$XDG_STATE_HOME/rex/home-manager-init.lua` and sets `REX_CONFIG` for the Rex
service and shell sessions. Leaf updates the state line there and requests a
reload on transitions. A Home Manager switch regenerates the copy. The module
test checks the idle and document actions with Rex's config evaluator and
records Leaf's reload requests in an isolated fixture.

## Agent hooks

Claude Code, Codex, Pi and Antigravity are recognized by Leaf's built-in pane
detection. Automatic plan hooks are blocked upstream in v0.22.1. A hook can
wait up to 24 hours for a human verdict, and this release has no hook-specific
switch that dispatch can use to bypass the wait while leaving manual review
available. The registry still installs the skills, and manual plan review is
available through `leaf plan`.
