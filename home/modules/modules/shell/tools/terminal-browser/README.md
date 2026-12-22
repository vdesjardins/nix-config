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

## Agent skill

Upstream ships one skill (`terminal-browser`; a Codex variant only adds a note
to run the CLI outside Codex's sandbox) and no MCP server or hooks. It teaches
agents `terminal-browser open --split`, `ls` and
`terminal-browser action -- <agent-browser command>`, which drives a tab over
CDP. The module can register the skill in every enabled agent target:

```nix
modules.shell.tools.terminal-browser.agentSkill.enable = true;
```

It is off by default and needs the module itself enabled. Nothing is written to
agent or editor configuration by the browser (`terminal-browser setup` stays
unused).

Why only the skill:

- An MCP server would duplicate `agent-browser`'s command set, which
  `terminal-browser action` already speaks, with no gain for shell-capable agents.
- Overlap: the Browse MCP and the `agent-browser` skill drive a separate
  Firefox or Chrome. This skill drives the pane the user is looking at, so it
  suits showing a page or local HTML beside the conversation and live
  debugging; keep the others for unattended automation and login hand-offs.
- Rex splitting is built in (`--split` finds the pane), so no wrapper is needed.

Security: the browser keeps one persistent profile, so an agent driving it
acts with whatever sessions the user logged into there, and page content is
untrusted input that can carry prompt injection. Leave the skill off for
agents you do not trust with those sessions, avoid logging into sensitive sites
in this profile, and treat pages that publish WebMCP tools marked
`readOnly: false` or `consequential: true` as requiring confirmation.
`terminal-browser clear-browsing-data` signs everything out.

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

## Render settings

The `render` options write `~/.config/terminal-browser/settings.json`. The
defaults are `transport = "inline"` and `fps = "30"`, chosen from the
measurements below; set an option to null to leave upstream's automatic choice,
and set all of them null to stop writing the file. While the file exists it is
read-only like `shortcuts.json`, so `terminal-browser config set` and the
in-app settings cannot save.

```nix
modules.shell.tools.terminal-browser.render = {
  transport = "shared"; # shared | file | inline (default inline)
  fps = "display";      # display | uncapped | a number (default 30)
};
```

Also available: `presenter` (`full`, `patched`, `animation`), `tiles` (`on`,
`off`) and `imageRate` (MB/s). Transport and presenter apply to new windows.

### Scrolling measurements (Rex)

Measured once on one machine (Terminal Browser 0.19.0, Rex 1.0.2): a throwaway
browser with its own settings scrolled a page at 10 px per frame while `/proc`
was sampled. The first tables use an undisplayed Rex session, so they leave out
Rune client cost; the Rune table below is a displayed pane. Ghostty was not
measured.

What `auto` picks in Rex: shared memory transport, 256×256 tiles. Rex answers
the shared-memory and direct probes, but rejects raw-pixel file transmission
(`EBADF: a file transmission must be a PNG`), so `file` shows nothing useful.
The browser has no GPU under its headless Ozone backend; Chromium paints with
software rendering at any size.

Page frame rate by pane size, `diff.html`-style page, median of two runs; CPU is
percent of one core:

| Pane | Transport | Frames/s | Browser CPU | Rex server CPU | Bytes to pty |
| --- | --- | --- | --- | --- | --- |
| 100×30 | shared (auto) | 60 | 26 | 8 | 50 KB/s |
| 100×30 | inline | 60 | 22 | 2 | 3.0 MB/s |
| 200×55 | shared (auto) | 60 | 72 | 26 | 167 KB/s |
| 200×55 | inline | 60 | 48 | 2 | 3.0 MB/s |
| 300×80 | shared (auto) | 60 | 131 | 37 | 183 KB/s |
| 300×80 | inline | 60 | 93 | 2 | 3.1 MB/s |
| 400×110 | shared (auto) | 46 | 198 | 38 | 183 KB/s |
| 400×110 | inline | 47 | 161 | 3 | 3.8 MB/s |
| 400×110 | shared, `fps = "30"` | 30 | 142 | 37 | 182 KB/s |
| 400×110 | inline, `fps = "30"` | 30 | 104 | 3 | 3.8 MB/s |

Displayed in Rune (3730×1959 px pane, scale 1, two runs each), where the client
does real work:

| Transport | fps cap | Frames/s | Browser CPU | Rex server CPU | Rune CPU | Bytes to pty |
| --- | --- | --- | --- | --- | --- | --- |
| shared (auto) | display | 48 | 209 | 104 | 23 | 136 KB/s |
| shared (auto) | 30 | 30 | 145 | 104 | 22 | 139 KB/s |
| inline | display | 48 | 174 | 4 | 11 | 4.5 MB/s |
| inline | 30 | 30 | 112 | 4 | 11 | 4.5 MB/s |

At this size the shared transport saturates a Rex server core, while inline
leaves it idle and halves Rune's CPU. Page frame rates match; whether the
presented frames lag under shared was not measured directly.

Presenter and tiles made no measurable difference at 200×55 (60 frames/s in all
48 transport × presenter × tiles cells that Rex accepts). The bottleneck is
Chromium's software painting, which grows with the pane's pixel count and misses
60 frames/s around 400×110 cells at 10×20 px. Transport changes who pays: shared
memory costs the Rex server about a quarter to a third of a core, inline costs the
browser less but sends 3–4 MB/s through the pty, which the Rex client must decode
(11% of a core in Rune). Capping `fps` at 30 keeps frames steady and cuts browser
CPU by about a third, but is not enough to choose a new default.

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
