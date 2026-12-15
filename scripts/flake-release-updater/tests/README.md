# Flake Release Updater Test Suite

This directory contains the offline unit, contract, workflow, and adversarial
cross-module regression tests for `scripts/flake-release-updater`.

## Running Tests

All mandatory checks are 100% offline, deterministic, and require no GitHub
credentials or network access.

```sh
# Targeted adversarial regression suite only (fast, ~0.5s):
nix develop -c env PYTHONPATH=scripts/flake-release-updater \
  pytest scripts/flake-release-updater/tests/test_adversarial_regression.py -v

# Full pytest suite (unit + contract + Dagu workflow + adversarial):
nix develop -c env PYTHONPATH=scripts/flake-release-updater \
  pytest scripts/flake-release-updater/tests -q

# Sandboxed Nix flake check (automatically discovered by checks/README.md):
nix develop -c nix build --no-link \
  .#checks.x86_64-linux.module-scripts-flake-release-updater-check-offline-suite
```

## Coverage and Guarantees

`test_adversarial_regression.py` exercises the real discovery, annotation,
GitHub resolver, planner, transactional editor, CLI, and `workflow_report`
modules together against synthetic GitHub HTTP fixtures and isolated temporary
flake trees:

- **End-to-end CLI & simulated Dagu ordering**: `discover` -> `plan` (read-only)
  -> `apply` -> `workflow_report --validate-only`, verifying default SemVer
  upgrades (numeric >9, prerelease/draft filtering), custom `# nix-update:
  version-regex=...`, `# nix-update: skip`, branch/commit preservation,
  query/subdir URL preservation, quoted attributes, stale `flake.lock`
  handling, no-release repositories, and no-downgrade/equal-version behavior.
- **Offline Nix evaluation**: Evaluates `(import ./flake.nix).inputs` offline
  with `nix-instantiate` (supplied in `default.nix`) to prove Nix parses and
  evaluates the rewritten declarations to the exact expected URLs.
- **Per-input skips vs. transaction-wide aborts**:
  - Per-input skips (`skipped_by_annotation`, `branch_or_non_semver`,
    `ambiguous_ref_collision`, `commit_pin`, `dynamic_url`,
    `unsupported_url_form`, `no_releases`) leave that input untouched while
    allowing healthy sibling candidates to upgrade.
  - Transaction-wide aborts (malformed/orphaned `# nix-update:` comments,
    duplicate inputs, 429 rate-limit/API errors, timeouts, `KeyboardInterrupt`
    during atomic replace, fatal malformed JSON, and concurrent `flake.nix`
    edits) abort without partial writes, stray `.tmp` files, or `flake.lock`
    mutations.
- **Secret redaction**: Synthetic tokens injected into transport errors or HTTP
  bodies are asserted absent from stdout, stderr, JSON reports, and summaries.
- **Seeded invariant checks**: Explicitly validates that seeded contract
  violations (e.g., missing `target_ref` on `UPDATED`, summary mismatches, and
  leaked tokens) fail validation.

## Offline vs. Live Smoke Boundary

- **Mandatory checks** (above) never contact GitHub, never run `nix flake
  update` against live upstreams, and never deploy host/user configurations.
- **Live upstream / live Dagu validation** is intentionally separated and
  opt-in: passing offline checks proves parser, resolver, planner, editor, CLI,
  and report-formatting contracts, not live GitHub API availability or live
  Dagu scheduler execution.
