# User services

Home Manager installs services that start on their own and do their work in the
background. They must be running after a switch and do what they describe.

## Sub-features

- `wired`: an active target wants the unit, so a switch starts it.
- `current`: the running process is the one the build installs.
- `effect`: the service's visible result appears.

## How to get to it (user POV)

- Log in, or switch the configuration: services start by themselves.
- Use the feature the service backs, such as closing the last window of a Rex
  session.

## Driving it with systemctl and the service's client

Preconditions: built, and the doctor exits 0 for the unit.

- Wiring and process: the doctor reports `wanted by`, `state` and `process`.

- Errors: `journalctl --user -u <unit> --since "<start>"` shows none.

- Effect, for `rex-close-empty-sessions.service`:

  ```sh
  rex session new --autostart=false verify-live-empty -- sleep 4
  rex session new --autostart=false verify-live-control -- sleep 60
  rex session ls --autostart=false
  sleep 12
  rex session ls --autostart=false
  journalctl --user -u rex-close-empty-sessions --since "<start>" -o cat
  rex session kill --autostart=false verify-live-control
  ```

  Both sessions are listed first. Afterwards only `verify-live-control` is, and
  the journal says `closed empty session verify-live-empty`.

- Effect, for another service: find the action its module configures, under
  `home/modules/modules`, and add the recipe here once it has run.

## Gotchas

- `rex.service` is kept running across switches, so it can lag the installed
  version until restarted. The doctor reports it as stale. Restarting it ends
  every Rex session: leave that to the user.
- A unit can match the build while a config file it reads does not.
- A service started by a timer or socket has no `wanted by` target of its own:
  check the `.timer` or `.socket` unit too.
