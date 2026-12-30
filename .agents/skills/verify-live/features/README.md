# Live verification map

The maintained source of recipes for the `verify-live` skill.

## Baseline preconditions

- Linux, in the user's own session, with `systemctl --user` reachable.
- A fresh build of this worktree, and the doctor run for each unit driven.

## Driving conventions

- Start each recipe by noting the time, to bound the journal.
- Name every object the run creates `verify-live-<something>`.

## Proof and skip reporting

- Capture the action and the resulting state, not only the final state.
- Report an unreachable path with the command tried and the unmet precondition.

## Features

- [User services](./user-services.md): start and wiring checks for any unit,
  with a worked behavior proof for the Rex session closer.
- [Unit health alerts](./unit-health-alerts.md): stopping a unit on `v` reaches
  Discord.

Falcon alerting is proven in a sandbox by the
[verify-falcon-alerting](../../verify-falcon-alerting/SKILL.md) skill.

Not mapped yet: agent skill and MCP discovery, other falcon services, desktop
and terminal behavior.
