---
area: desktop
status: accepted
date: 2026-12-23
---

# Leaf writable Rex config copy and manual plan review

Home Manager installs a writable runtime copy of Rex's config at
`$XDG_STATE_HOME/rex/home-manager-init.lua` (pointed to by `REX_CONFIG`) so
Leaf can update its state line and trigger Rex palette reloads, and keeps Leaf
plan reviews manual (`leaf plan`) instead of enabling automatic agent plan
hooks.

## Considered Options

- **Read-only `xdg.configFile` symlink for Rex** — Leaf's state-write failure is
  silent at idle, but when a document opens the failed write prevents Leaf from
  requesting a palette reload, leaving **Ask Agent About Selection** hidden
  until Rex reloads for another reason.
- **Enabling automatic Leaf plan hooks for coding agents** — in Leaf v0.22.1,
  a plan hook can block for up to 24 hours waiting for a human verdict with no
  hook-specific switch for dispatched/unattended agents to bypass the wait while
  keeping manual review available.

## Consequences

- Every Home Manager switch regenerates
  `$XDG_STATE_HOME/rex/home-manager-init.lua`; manual edits there are not
  durable across switches.
- The registry still installs Leaf's seven upstream skills, and manual plan
  review remains available via `leaf plan`; revisit automatic plan hooks once
  upstream adds a non-blocking or dispatch bypass flag.
