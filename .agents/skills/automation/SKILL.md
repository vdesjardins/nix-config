---
name: automation
description: Use when changing the flake release updater, the nix-update Dagu workflow, other Dagu DAGs, CI workflows or scheduled tasks.
---

# Automation

Follow these ADRs; to change a decision, supersede its ADR:

- [CST-only fail-closed flake release updater inside the Dagu nix-update DAG](../../../docs/adr/0017-flake-release-updater-cst-and-fail-closed-policy.md)
- [Hybrid macOS testing: local dev-mac plus GitHub-hosted macos-latest CI](../../../docs/adr/0021-hybrid-macos-testing-and-ci.md)

## Update pipeline

- Keep one pipeline, `hosts/modules/linux/shared/dagu/dags/nix-update.yaml`,
  producing one pull request. Add no Renovate, second updater or separate input
  registry.
- `flake.nix` is the source of truth for inputs; `flake.lock` is advisory.
- The updater in `scripts/flake-release-updater` parses with `tree-sitter-nix`,
  never `nix eval`, and edits only the ref literal.
- Take candidates from GitHub Release objects only. Fail closed on malformed
  annotations and API errors, and never downgrade.
- Never log tokens or `Authorization` headers.
- Keep report files outside the git worktree, so `git add -A` skips them.
- A failed run leaves its update and fix attempts uncommitted in
  `/var/lib/nix-auto-update/repo` on falcon, with `ai-fix-notes.md` in
  `/var/lib/dagu`. Recover them before the next run resets the checkout.

## Dagu

- Steps do not inherit the service environment. A variable set on
  `systemd.services.dagu` reaches a step only if
  `DAGU_ENV_PASSTHROUGH_PREFIXES` covers it.
- Fail loudly when a dependency such as Beads is unreachable; an agent step can
  exit 0 although its tool is down.

## CI

- Add static checks as pre-commit hooks. `.github/workflows/test.yaml` already
  runs `prek run -a` and Linux module tests on `ubuntu-latest`, plus the
  `aarch64-darwin` isolation sweep, module tests, and `dev-mac` system build on
  `macos-latest`; add no separate action.

Operator details:
[FLAKE_RELEASE_UPDATES.md](../../../docs/FLAKE_RELEASE_UPDATES.md). Annotation
syntax is in the `nix-style` skill; tests are in the `testing` skill.
