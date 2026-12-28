---
area: testing
status: accepted
date: 2026-12-28
---

# On-demand macOS testing on dev-mac over Tailscale

Run `aarch64-darwin` checks directly on the `dev-mac` laptop over Tailscale/SSH
(`make check/darwin`, `make test/all`) using the same Nix-store flake transport
as `make dev-mac/generate`, rather than running a macOS job in GitHub Actions.
Darwin checks are run on demand (and when deploying to `dev-mac`) while
GitHub Actions continues to run the `x86_64-linux` checks on `ubuntu-latest`.

## Considered Options

- **GitHub-hosted `macos-latest` / `macos-15` (arm64) CI job** — tried on PR
  #477 and dropped because GitHub-hosted macOS arm64 runners repeatedly hit
  15-minute runner acquisition cancellations (`steps: []`) due to capacity
  constraints, blocking PR merges.
- **Self-hosted GitHub Actions runner on `dev-mac`** — blocks pull requests
  whenever the MacBook lid is closed, asleep, or travelling, adds runner daemon
  maintenance, and introduces PR-code execution risk on a personal laptop.

## Consequences

- `checks.aarch64-darwin` exposes `module-tests`, `isolated-*`, and
  `darwin-dev-mac` (`darwinConfigurations.dev-mac.system`).
- Linux-only test suites must declare Linux `systems`, darwin-only suites must
  declare `["aarch64-darwin"]`, and Linux-only Home Manager modules must be
  listed in `checks/module-independence-sweep.nix` so neither platform fails on
  the other's modules.
- `isolated-modules.py aarch64-darwin` and `nix eval` of darwin check
  derivations still run on Linux (`v`); full `aarch64-darwin` builds and
  runtime checks run on `dev-mac` via `make check/darwin` or `make test/all`.
