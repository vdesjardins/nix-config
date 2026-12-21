# Crit (`crit.md`)

Installs `crit` from the pinned `llm-agents` flake input and optionally installs
its bundled agent skills (`crit`, `crit-cli`, `crit-story`) across enabled
coding agents.

## Local-first defaults & Rex

`crit` binds strictly to `127.0.0.1` on an ephemeral port with no network
exposure. When running inside a remote **Rex** session, keep `crit`
loopback-only and forward/open it on demand with:

- `rex open http://127.0.0.1:<port>`
- `rex forward open` on the terminal block

## Which browser opens

`openCommand` names an executable that receives the review URL. Activation
writes it to `open_cmd` in crit's global config, keeping every other key and
leaving an `open_cmd` you set by hand alone. crit uses the platform default
browser when the option is null or the command fails.
