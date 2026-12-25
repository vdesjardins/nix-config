---
area: nix-style
status: accepted
date: 2026-12-25
---

# Override an upstream flake instead of repackaging it

When a tool is missing from nixpkgs and its repository ships a flake, we consume
it as a flake input following our nixpkgs and fix incompatibilities with
`overrideAttrs`. Upstream then owns the build, dependency list and tests; a
build failure against our nixpkgs is a reason to override, not to copy the
derivation. `gputaskman` is the case that set this: a local package was written
because upstream's `uv_build` bound rejected our pin, though one `postPatch`
fixes it.

## Considered Options

- **Local derivation in `packages/`** — duplicates upstream's build and leaves
  us to track its dependencies and hashes.
- **Input with its own locked nixpkgs** — builds unchanged, but adds a second
  nixpkgs to the lock file and can duplicate dependencies in the closure.

## Consequences

- An override can break on an input update; `--replace-fail` makes that a build
  failure.
- The package comes from a module option, not from this flake's `packages`, so
  there is no `nix run .#<name>` for it.
