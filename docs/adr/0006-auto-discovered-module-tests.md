---
area: testing
status: accepted
date: 2026-12-23
---

# Auto-discovered module test suites in flake checks

The flake recursively discovers `tests/default.nix` suites across the repository
and exposes them under `checks.<system>.module-tests` (and individual
`module-<path>-{assertions,check-<name>}` checks), rather than maintaining a
central test registry or adding an external Nix test framework.

## Considered Options

- **Manual test registry in `flake.nix`** — easy to forget when adding a module
  and creates merge-conflict hotspots.
- **`nix-unit`** — adds another flake input and duplicates the flake-check
  wiring already provided by `checks/module-tests.nix`.
- **`nixosTest` for Home Manager modules** — Linux-only and too slow for 170+
  reusable Home Manager modules.

## Consequences

- Home Manager test suites must live inside a module directory that already has
  a `default.nix`; otherwise Home Manager module auto-discovery would import
  `tests/default.nix` as a module.
- Suites return only `{ systems?, assertions?, checks? }`, unsupported systems
  leave assertion/check bodies unevaluated, path-name collisions fail
  evaluation, and all checks must stay deterministic and offline.
