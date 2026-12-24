---
area: desktop
status: accepted
date: 2026-12-23
---

# Terminal Browser skill-only integration and inline 30 fps render defaults

Terminal Browser is exposed to AI agents solely via an opt-in skill
(`agentSkill.enable = false` by default, no MCP server), and its Nix-managed
`settings.json` defaults to `transport = "inline"` and `fps = "30"` instead of
upstream's `auto` (`shared` transport, display frame rate). The skill teaches
`terminal-browser action -- <agent-browser command>`, which already speaks CDP
without duplicating `agent-browser` in an MCP server, while `inline` + `30` fps
avoids saturating the Rex server during software-rendered scrolling.

## Considered Options

- **Building a Terminal Browser MCP server** — duplicates `agent-browser`'s
  command set with no benefit for shell-capable agents.
- **Keeping upstream `auto` (`shared`) transport and display fps** — benchmarks
  in Rex + Rune (3730×1959 px pane) showed `shared` saturates a Rex server core
  (104% CPU) while `inline` drops Rex server CPU to 4% and halves Rune CPU
  (23% to 11%); capping at 30 fps cuts Chromium software-painting CPU by ~35%.
- **Using `file` transport** — Rex rejects raw-pixel file transmission
  (`EBADF: a file transmission must be a PNG`).

## Consequences

- `shortcuts.json` and `settings.json` are read-only Nix store links, so
  `terminal-browser config set` and in-app preference edits cannot save; changes
  must be made in Home Manager.
- Because Terminal Browser uses a single persistent profile shared with the
  user's sessions, `agentSkill.enable` stays opt-in and should not be enabled
  for untrusted agents.
- Use Terminal Browser for live in-pane viewing/debugging alongside a
  conversation; keep Browse MCP and `agent-browser` for separate-browser
  automation and login hand-offs.
