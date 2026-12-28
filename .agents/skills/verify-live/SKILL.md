---
name: verify-live
description: Use when a change to a systemd user service must be proven on the running system, before reporting it as working or after it is applied.
---

# Verify live

A build proves the files, not the running system. This skill proves a user
service of this repository on the current Linux machine. Features are mapped in
[features/README.md](features/README.md): read the matching one first.

Applying stays on request: see `AGENTS.md`. Without it, do the steps under
Launch and Doctor, and report the live behavior as unverified.

## Launch

The system manager already runs the services, so "launch" means building the
configuration to compare them with:

```sh
nix develop -c make hm/generate
```

Ready: `result/home-files` exists. `make host/generate` overwrites `result`, so
build again after it.

Before apply, inspect what the build would install:

- The unit under `result/home-files/.config/systemd/user`.
- Its `*.wants` links. A switch starts it only if an active target wants it.
- The generated config files it reads.

## Doctor

Run it before driving anything, and again after any surprise:

```sh
python3 scripts/verify-live/unit_doctor.py <unit>.service
```

- Exit 0: the live unit is evidence for this build.
- Exit 1: read the `FAIL` lines. "differs from this build" means it is not
  applied, so live behavior is that of the old configuration. "stale or a
  wrapper" means compare `ps -o args= -p <pid>` with the unit's `ExecStart`.
- Exit 2: nothing was checked.

It compares the unit and its drop-ins only. Compare each config file the service
reads with `cmp`, between `result/home-files` and `$HOME`.

A `WARN` needs an explanation in the report.

## Drive

Trigger the behavior the way a user would, using the feature file's recipe. Act
on objects the run created, named `verify-live-<something>`. Pair each positive
case with a control that must not change.

Restarting a service or applying a configuration needs a request: it can end the
user's sessions.

## Evidence

Keep, in the session scratchpad or the pull request:

- The doctor output.
- The state before the action, the action, and the state after.
- The journal for the run: `journalctl --user -u <unit> --since "<start>"`.

`active (running)` alone is not proof that the service does its job.

## Cleanup

Remove only what the run created, by name, and check that it is gone. Keep the
evidence.
