---
area: testing
status: accepted
date: 2026-12-27
---

# Hybrid macOS testing: dev-mac and GitHub-hosted CI

Run `aarch64-darwin` checks locally on the `dev-mac` laptop over Tailscale/SSH
(`make check/darwin`, `make test/all`) using the same Nix-store flake transport
as `make dev-mac/generate`, while running pull-request and `main` CI checks on
GitHub-hosted `macos-latest` (arm64) runners in `.github/workflows/test.yaml`.
Because `vdesjardins/nix-config` is public, GitHub-hosted `macos-latest` minutes
are free, always available when the laptop is asleep or travelling, and avoid
running untrusted pull-request code on a personal laptop.

## Considered Options

- **Self-hosted GitHub Actions runner on `dev-mac`** — avoids remote CI compute
  and reuses the laptop's Nix store, but blocks pull requests whenever the
  MacBook lid is closed, asleep, or travelling, adds runner daemon maintenance,
  and introduces PR-code execution risk on a personal machine.
- **Local `make check/darwin` plus manual commit-status push (no macOS CI)** —
  uses only the laptop, but cannot run automatically on GitHub-side rebases or
  edits and stalls `wrap-up`/`ship-it` whenever `dev-mac` is offline.

## Consequences

- `checks.aarch64-darwin` exposes `module-tests`, `isolated-*`, and
  `darwin-dev-mac` (`darwinConfigurations.dev-mac.system`).
- Linux-only test suites must declare Linux `systems`, darwin-only suites must
  declare `["aarch64-darwin"]`, and Linux-only Home Manager modules must be
  listed in `checks/module-independence-sweep.nix` so neither platform fails on
  the other's modules.
- The `darwin` CI job is currently informational, matching the existing Linux
  job (which has no required status checks configured on `main`); `wrap-up`'s
  check-wait helper still waits on all PR check runs. Once consistently green,
  both `pre-commit-hook` and `darwin` can be added to branch protection's
  required status checks.
