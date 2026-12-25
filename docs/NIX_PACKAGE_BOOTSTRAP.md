# Adding Nix Packages

## Integration

- Complete the source-selection checks below before creating a local derivation.
  Add or update inputs only when requested.
- Local packages live at `packages/<name>/package.nix` and are discovered by
  `lib.packagesFromDirectoryRecursive` in `flake.nix`; no registry edit is needed.
- Follow a similar package and use a builder suited to upstream's build system.
  Pin the source and dependency hashes; set `meta.mainProgram` to the installed
  executable, with description, homepage, license, and supported platforms.
- Make new files visible to the flake: stage them in Git, or verify that Jj tracks
  them in the working change. Package discovery does not require a flake update.

## Source Selection Before Packaging

Check these sources in order and record the result before writing a derivation:

1. Check the pinned nixpkgs and existing flake inputs for the package and required
   features, not just whether a package name exists.
2. Check the project's upstream repository for `flake.nix`, `default.nix`, and
   supported Nix installation instructions. Inspect both the intended release
   and current upstream when they differ.
3. If an existing input's pinned package is too old, inspect that input's current
   upstream revision. Compare its package version, required features, platforms,
   wrappers, and runtime dependencies against the requested behavior.
4. Prefer a targeted input update that supplies a suitable package over adding
   or maintaining a custom package here. The user is willing to update inputs
   for this purpose; an old lockfile is not a reason to skip checking upstream.
   Confirm authorization for the update, limit it to the necessary input and its
   required dependency changes, and report other packages affected by that input.
5. An upstream flake that fails only against our nixpkgs is still the source: add
   it with `follows` and fix it with `overrideAttrs`
   ([ADR 0020](adr/0020-upstream-flakes-over-local-derivations.md)).
6. Create a local derivation only when those sources do not meet the requirement
   or there is a concrete reason not to use them. Explain that reason and ask
   first. If a local package becomes unnecessary after an input update, remove it
   and use the input.

## Hashes and Validation

Run commands through the development shell:

```bash
nix develop -c nix build '.#<name>'
nix develop -c prek run -a
```

For new fixed-output hashes, start with `lib.fakeHash`, build the specific
package, and replace the placeholder with the **computed `got:` hash**, not the
`specified:` or expected value. Repeat for dependency hashes as needed. Do not
use `nix flake check` to compute hashes or assume every builder needs two hashes.

Inspect formatter changes and rerun checks until they pass. Verify the installed
entry point with a harmless command such as `--version` or `--help`; where
relevant, test runtime dependency resolution, not just compilation. Report any
untested platforms or integrations.

If exposing the package through Home Manager, follow the
[Home Manager guide](HM_MODULE_BOOTSTRAP.md) and build the affected configuration.
Do not activate or change VCS history without permission.

## Examples

- [context7](../packages/context7/package.nix): npm package with a committed lockfile.
- [openshell](../packages/openshell/package.nix): Rust source build and sandbox tests.
- [tmux-mcp](../packages/tmux-mcp/package.nix): Node package and runtime integration.
