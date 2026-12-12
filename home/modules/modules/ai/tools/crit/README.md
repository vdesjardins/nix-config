# Crit (`crit.md`)

Installs `crit` from the pinned `llm-agents` flake input and optionally installs
its bundled agent skills (`crit`, `crit-cli`, `crit-story`) across enabled
coding agents.

## Local-first defaults & Rex

`crit` binds strictly to `127.0.0.1` on an ephemeral port with no network
exposure. When running inside a remote **Rex** session, keep `crit`
loopback-only and forward/open it on demand with:

- `rex open http://127.0.0.1:<port>` (or set `"open_cmd": "rex open"` in
  `~/.crit.config.json`)
- `rex forward open` on the terminal block
