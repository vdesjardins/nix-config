# Browse MCP

`modules.ai.mcp.browse.enable` installs Browse and registers its stdio MCP server
for each enabled Pi, Claude Code, Codex, OpenCode, and Antigravity agent.
The AI tools role enables it by default through
`roles.ai.tools.mcp.browse.enable`.

The registered command is the Nix-managed `browse mcp` binary. OpenCode v2 uses
`mcp.servers.browse` and `disabled = false`; the other agents get their native
schemas. Disabling an agent removes this module's entry for that agent. Disabling
Browse removes its package contribution and all owned entries without touching
other servers or deleting runtime state.

## Browser connection is separate

With the Firefox module's policies enabled, the Browse add-on is installed from
AMO alongside the other add-ons. Its version must match the Browse package, so
bump both together. The add-on can read and change every site; pair it with
`browse firefox --webext`. With 0.5.1 the add-on could not run page scripts or
CSS locators, and its clicks did not open Home Assistant's menus; snapshots,
screenshots and navigation worked. Use the direct driver below for such pages.

Applying this configuration does not restart Firefox, install a Chromium
extension, pair a browser, or grant access to logged-in profiles. After applying,
restart the agent or reload its MCP connections.

For Firefox, start with a separate clean profile:

```sh
browse firefox --dedicated
browse status
```

This opens a browser window and connects it through WebDriver BiDi. Firefox
support is beta. Sign in only to the accounts you want the agents to use. To
connect your existing Firefox profile instead, read `browse firefox --help`:
`--relaunch` restarts Firefox, restores normal tabs, and loses private windows.
Do not run that against someone's current session without permission.

For Chromium-family browsers, install the upstream Browse extension from the
Chrome Web Store, then pair it with `browse pair` using the extension's options.
The pairing code is a credential: do not save it in Nix or send it to an agent.
Use `browse pair --list` to inspect paired browsers and `browse disconnect` to
release a directly driven browser. The upstream guide describes revoking
extension pairings separately.

Do not run `browse install` to manage agent configs here. Nix already owns them,
and the upstream installer may try to modify their symlink targets.

## Packaging and updates

Browse comes directly from the pinned `llm-agents` input. There is no local
Browse derivation. The updated input supplies version 0.3.1 with Firefox support
and a wrapper that forces `OPENCODE_BROWSER_AUTO_UPDATE=off` for CLI, MCP, and
child relay processes. Updates come through Nix, not Browse's installer or
package-manager update mechanism. The Off mode prevents installations, but
upstream still checks for updates.

The input follows the repository's nixpkgs pin, which supplies the required Rust
toolchain. Updating `llm-agents` can also update other agent packages; review the
resulting Home Manager changes.
The module installs FFmpeg alongside Browse for recording conversion; Linux also
gets xdg-open.

Runtime pairing keys, relay tokens, and profiles stay in writable user data
outside the Nix store. No token or browser login is embedded in configuration.

## Trust and limits

Agents can read and act through accounts signed in to the connected browser.
Content sent back to an agent can reach its model provider. The local relay is
loopback-only by default; this module does not enable remote access.

Browse's `readOnly` and origin restrictions are navigation guardrails, not a
security boundary. Page JavaScript can still make authenticated requests. A
separate browser profile limits available accounts; it does not make untrusted
pages or agent-generated actions safe. Keep consequential actions under explicit
user approval and treat page content as untrusted input.

## Validation

```sh
nix develop -c nix build --no-link \
  '.#homeConfigurations."vince@v".config.modules.ai.mcp.browse.package'
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link
nix develop -c make hm/generate
nix develop -c prek run -a
```

The upstream package owns its build and install tests. The discovered module
suite checks all five adapters, module/agent disable behavior, and preservation
of unrelated servers. It also runs
`tests/test-mcp.py` to verify MCP initialization and tool discovery in a sandbox
without a browser or model.
The macOS fixture explicitly enables every adapter for schema testing even when
some agents are normally disabled on that host.

These checks do not verify a live browser connection, each agent's MCP client,
website interactions, or Firefox's behavior under Niri.

Upstream: <https://github.com/anomalyco/browse/tree/v0.3.1>.
