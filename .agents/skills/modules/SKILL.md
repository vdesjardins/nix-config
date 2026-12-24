---
name: modules
description: Use when adding or changing a Home Manager or NixOS module, role, user or host setting, or user service in this repository.
---

# Modules

Why: ADRs in [docs/adr](../../../docs/adr/) with `area: modules`.

## Layout

- Put reusable Home Manager modules under `home/modules/modules/` and roles
  under `home/modules/roles/`. Both are discovered; add no import.
- Follow the neighboring layout, `<name>.nix` or `<name>/default.nix`, and name
  the option `modules.<category>.<name>`.
- Track new files (stage in Git, verify in Jj) or the flake will not see them.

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
- A variable on the Dagu service reaches a step only if
  `DAGU_ENV_PASSTHROUGH_PREFIXES` covers it.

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
| Spotifyd | Keep the pre-start network wait; a user unit cannot order on system `network-online.target` | [README](../../../home/modules/modules/shell/tools/spotifyd/README.md) |
| Atuin server (falcon) | Tailnet only: no nginx, LAN or Funnel; registration stays closed | [README](../../../hosts/modules/linux/shared/atuin/README.md) |
| ESPHome | The dashboard has no login: keep it on loopback | [README](../../../hosts/modules/linux/shared/esphome/README.md) |
| Grafana alerting | One fragment per monitoring track; no secrets, use `$__file{...}` | [README](../../../hosts/modules/linux/shared/grafana/fragments/README.md) |

Validate as the `testing` skill describes.
