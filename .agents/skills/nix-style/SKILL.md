---
name: nix-style
description: Use when writing Nix, adding or updating a package, overlay or flake input, computing hashes, or formatting and linting.
---

# Nix style and packaging

## Style

- Obey `.editorconfig` and the pre-commit hooks; run
  `nix develop -c prek run -a` until it passes.
- Comment only constraints and decisions the code does not show.
- Put Python, shell and JS/TS in their own files, not inline in `.nix`.

## Choose a source before packaging

Decision:
[Override an upstream flake instead of repackaging it](../../../docs/adr/0020-upstream-flakes-over-local-derivations.md).

Check in order, and record the result:

1. Pinned nixpkgs and existing flake inputs, including required features.
2. The upstream repository's `flake.nix`, `default.nix` and Nix instructions.
   Read the repository itself; a published release archive can omit them.
3. The newer revision of an existing input whose package is too old.
4. Prefer a targeted input update (ask first) over a local derivation.
5. Upstream flake: build it both with its own lock and with
   `--override-input nixpkgs` set to our revision. If only ours fails, add the
   input with `follows` and fix it with `overrideAttrs` (ask before adding it).
6. Otherwise, ask before writing a derivation, stating what each check found. A
   ticket that says "package it" does not skip these steps. Remove the
   derivation once an input suffices.

## Local packages

- Create `packages/<name>/package.nix`; it is discovered automatically.
- Set `meta.mainProgram`, description, homepage, license and platforms.
- Get hashes from a targeted `nix build '.#<name>'` with `lib.fakeHash`, using
  the `got:` value. Never use `nix flake check` for this.
- Run the built program (`--version`, `--help`), not only the build.

## Updates

- Update inputs only when asked, one at a time. Update packages with
  `./infra.nu nix-update`.
- Add a package that `nix-update` cannot update (local source, or an upstream
  without releases that is bumped by hand) to `skipped` in `infra.nu`, or the
  scheduled update fails.
- Freeze a release-pinned input in `flake.nix` with `# nix-update: skip`, or
  constrain it with `# nix-update: version-regex=...` (one capture group named
  `version`), in the comment block directly above the input.
- Mark work that waits on an upgrade with
  `# WAITING(<package> >= <version>): <what to do>`, and label its bead
  `upgrade-followup` after checking
  `bd list --label upgrade-followup --all` for duplicates.
- Harden a fetched skill with `postPatch` substitutions, see the `agents-mcp`
  skill.

## Binary cache

- Seed the cache from local builds with
  `nix run .#push-cache -- <installable>`.

## Read before changing

| Area | Rule | Details |
| --- | --- | --- |
| `agent-state-backup` | Snapshots hold credentials: keep the repository encrypted | [README](../../../packages/agent-state-backup/README.md) |
