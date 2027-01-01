---
name: modules
description: Use when adding or changing a Home Manager or NixOS module, role, user or host setting, or user service in this repository.
---

# Modules

Follow these ADRs; to change a decision, supersede its ADR:

- [Two-layer Home Manager module independence validation](../../../docs/adr/0007-two-layer-module-independence-validation.md)
- [Target-host passage secret provisioning at activation time](../../../docs/adr/0019-passage-activation-time-secret-provisioning.md)

## Layout

- Put reusable Home Manager modules under `home/modules/modules/` and roles
  under `home/modules/roles/`. Both are discovered; add no import.
- Follow the neighboring layout, `<name>.nix` or `<name>/default.nix`, and name
  the option `modules.<category>.<name>`.
- Validate new files without staging them in Git. Use a `path:` flake reference
  if the check needs untracked files. In Jj, verify the working change tracks
  the files.

## Writing a module

- Look for `programs.<name>` or `services.<name>` in the pinned Home Manager
  input first. Wrap it; do not duplicate its package, files or activation.
- Declare `enable` defaulting to false and guard all config with
  `lib.mkIf cfg.enable`.
- Use `lib.getExe` or `lib.getExe'`, and `my-packages` for repository packages.
  Verify CLI flags and upstream options against the pinned version.
- Gate Linux-only and Darwin-only packages and services by platform.

## Independence

- Read no other module's config or generated files. The allowed reads are
  `modules.home`, `modules.ai.agents.<name>.enable`,
  `modules.ai.registry.roots` and `modules.ai.registry.resolveMcp`.
- Set inert options of other modules (`keybindings`, `settings`,
  `shellAliases`) inside your own enable guard. Guard on the target's `enable`
  only for always-active sinks (`home.packages`, `systemd.user.services`).
- Let consumers declare a registration option and providers register themselves;
  never hardcode sibling tools in a consumer.
- List every module whose options you set in
  `checks/module-independence-sweep.nix` and in the `explicitDeps` of your test.

## Roles, users, services

- Expose a tool through a role by adding the role option and the assignment.
- Set user-specific services in `home/users/`, not in a shared role. Add
  privileged settings in the host configuration.
- List `default.target` in `WantedBy` for a user unit that follows a service; a
  switch starts only units wanted by an active target.
- For `falcon` services see the `falcon` skill; for Dagu see `automation`.

## State and secrets

- Keep secrets out of Nix expressions and the store; use Passage or private
  runtime files.
- Give token-refreshing apps writable state, and never overwrite it with stale
  secrets during activation.
- Document interactive setup. Do not authenticate or widen network exposure
  silently. Run no apply target unless asked.

## Read before changing

| Area | Rule | Details |
| --- | --- | --- |
| Google Drive mount | The mount is read-write; never replace an existing rclone config | [README](../../../home/modules/modules/services/google-drive/README.md) |
| SQLite backups | Keep them as user services with host lingering | [README](../../../home/modules/modules/services/sqlite-backups/README.md) |
| Pi Roam | Install the host policy first; review same-UID access before activation | [README](../../../home/modules/modules/services/pi-roam/README.md) |
| Spotifyd | Keep the pre-start network wait; a user unit cannot order on system `network-online.target` | [README](../../../home/modules/modules/shell/tools/spotifyd/README.md) |

Validate as the `testing` skill describes.
