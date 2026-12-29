# Home Assistant

`config/` is mounted read-only over the matching paths in `/config`; the rest of
`/config` stays writable state on the host.

- Deploying any change under `config/` recreates the container.
- UI-made automations, scripts, scenes and dashboards still work and are not in
  the repository.
- Home Assistant keeps HTTP and reverse proxy settings in `.storage/http` and
  ignores an `http:` block in YAML. A restore without `.storage` needs the
  trusted proxy `127.0.0.1` set again in the UI.
- The repository is public. Some entity ids carry people's names: rename the
  entity in Home Assistant before referencing it here, or use an aggregate
  (`entity_id: all`, a template sensor).

## Adding to the Home dashboard

`config/dashboards/home.yaml` holds one view per goal, built from `sections`
views and built-in cards (no HACS cards).

- A card: add it to a section of the matching view.
- A script, template sensor or helper: declare it in `config/packages/` (a new
  file is picked up, but must be tracked by git).
- A view: also add a shortcut under "More" on the `home` view and its path to
  the view set in `tests/check_config.py`.

`tests/check_config.py` also rejects unused definitions in
`home_overview.yaml`, AC entities that differ from
`../lib/climate-units.json`, and a `name` on a bedroom card.

```sh
nix develop -c nix build \
  '.#checks.x86_64-linux.module-hosts-modules-linux-shared-home-assistant-check-config'
```

The dashboard appears after `make falcon/apply`. Sidebar visibility and the
default dashboard (Home) are not declared here: they are set in the UI and
stored in `.storage`.

`config/packages/ac_groups.yaml` keeps AC units that share an outdoor unit in
one mode. It only reacts to changes made by a person (dashboard, remote): a mode
set by another automation or script is not corrected.

A build does not validate dashboard cards or automations. To try them, run the
image pinned in `default.nix` with a copy of `config/` and stand-in entities,
bound to loopback.
