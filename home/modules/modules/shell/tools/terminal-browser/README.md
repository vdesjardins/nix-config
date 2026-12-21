# Terminal Browser

[Terminal Browser](https://terminal-browser.com/) from the pinned `llm-agents`
input. When enabled alongside Leaf, it registers itself as
`modules.shell.tools.leaf.browserPackage` so `leaf browser` and browser-backed
PDF/HTML opening find it on `PATH` even from minimal environments such as Rex
palette actions.

```nix
modules.shell.tools.terminal-browser.enable = true;
```

## Crit reviews

The module registers `modules.ai.tools.crit.openCommand`. From a Rex pane
(`REX_BLOCK` set), `/crit` opens the review in a Terminal Browser split;
elsewhere crit uses the default browser.

## Shortcuts

`shortcuts` is written to `~/.config/terminal-browser/shortcuts.json`. The
module adds a chord for commands that terminal multiplexers, Rex among them,
commonly take first:

| Command | Added | Upstream, still bound |
| --- | --- | --- |
| Edit URL | `alt+d` | `ctrl+l` |
| Command palette | `alt+p` | `ctrl+k`, `alt+k` |

The file is read-only, so change shortcuts here; `terminal-browser config set
shortcuts.*` and in-app rebinding cannot write it.

## Changes to the upstream build

- The profile directory no longer depends on the store path, so logins and
  history survive rebuilds. After an update, run `terminal-browser shutdown` to
  stop a browser still running the previous build.
- Nothing is set up on first launch. Upstream would link agent skills and edit
  editor `settings.json` files; `terminal-browser setup` still does so on request.
- Update checks and `terminal-browser upgrade` are disabled. Telemetry and crash
  reports are disabled by `llm-agents`.

## Runtime requirements

- A terminal with the kitty graphics protocol (Rex, Ghostty, Kitty, and others).
- Electron is bundled (a patched fork, so nixpkgs' Electron cannot replace it).
  Without `DISPLAY` or `WAYLAND_DISPLAY` it runs headless.
- The Chromium sandbox needs unprivileged user namespaces, which NixOS enables
  by default. No setuid helper is installed.
