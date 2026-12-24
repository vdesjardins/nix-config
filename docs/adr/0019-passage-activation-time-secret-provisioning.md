---
area: modules
status: accepted
date: 2026-12-24
---

# Target-host passage secret provisioning at activation time

NixOS and Home Manager modules provision credentials on the target host at
activation or runtime from a local `passage` store into mode `0400`/`0600`
runtime files (consumed via `environmentFile`, `$__file{}`, `LoadCredential`,
`hashedPasswordFile`, or runtime commands) rather than committing encrypted
secrets to Git or passing them through Nix evaluation. Paired with `ripsecrets`
in `prek`, this ensures no secret material—neither plaintext nor
ciphertext—enters Git commits, the world-readable Nix store, or the deployment
closure transfer (`nixos-rebuild` / `make falcon/apply`).

## Considered Options

- **`sops-nix` or `agenix`** — commits encrypted secret files to Git and ships
  them through the Nix store and deployment transfer, transiting secret material
  through the build/deploy pipeline and adding a second key-management layer
  alongside `passage`.
- **Plaintext or interpolated values in Nix modules** — leaks credentials into
  Git history and `/nix/store`.
- **Rewriting Git history (`git filter-repo`) after a plaintext leak** —
  force-pushes all branches and invalidates clones/PRs without revoking
  already-exposed credentials; rotating exposed credentials is preferred (as
  chosen for Falcon's legacy SNMP communities, Mosquitto `pwfile`, and `admin`
  password hash).

## Consequences

- **Out-of-band host provisioning and fail-closed defaults**: each host's
  `passage` store is populated independently of Git, so activation scripts must
  handle missing entries safely on fresh hosts (for example, creating an empty
  `0400` Mosquitto `pwfile` with `allow_anonymous false`, writing a `.invalid`
  placeholder webhook so Grafana still boots, or preserving an existing runtime
  file if a later activation cannot read `passage`).
- **Reloads on rotation**: services that read secret files only at startup
  (such as Grafana, `snmp-exporter`, and Mosquitto) pair activation scripts with
  systemd `.path` units that run `try-restart` when runtime files change
  (`snmp-exporter` uses `restart`, to recover a start that failed on a missing
  secret);
  `users/admin.nix` orders activation via `users.deps`.
- **Placeholders only in Nix configs**: Nix-store config files hold only
  environment variable names or file indirections (`${SNMP_COMMUNITY_*}`,
  `$__file{...}`, `LoadCredential`), keeping credentials out of evaluated
  derivations.
