---
area: modules
status: accepted
date: 2026-12-23
---

# Two-layer Home Manager module independence validation

Reusable Home Manager modules under `home/modules/modules/` are validated by two
complementary layers: a fast `tree-sitter-nix` AST check in `prek` (Layer 1)
that flags implicit `config.xdg.configFile`/`config.home.file` and undeclared
`config.modules.<other>` reads, and a differential `homeManagerConfiguration` +
`extendModules` harness (`checks/module-independence-eval.nix`, Layer 2) that
runs per-module `isolated-*` checks comparing normalized observable surfaces
across empty baseline, disabled, enabled, and forced-disabled phases.

## Considered Options

- **Prose guidelines only** — drifts over time as modules accumulate cross-module
  reads and unguarded outputs.
- **Single monolithic Nix evaluation expression** — `builtins.tryEval` in Nix
  only catches `throw` and `assert`, not missing-attribute or type errors, so
  one broken module aborts evaluation and hides later failures.
- **Direct `cfgA == cfgB` comparison** — fails on functions, unforced
  derivations, and infinite fixpoint references.
- **Full pairwise module matrix (~14k pairs) or formal SMT/proof modeling** —
  pairwise evaluation is too slow for CI, and formalizing Nix's lazy module
  system creates a large model-to-reality gap.

## Consequences

- Each module is evaluated in isolation (batched across workers in `prek`) so a
  hard missing-attribute error cannot mask sibling failures; `xdg.configFile`
  `source`/`text` thunks are explicitly forced because lazy evaluation otherwise
  hides broken expressions, and `programs.*`/`services.*` inspection is guarded
  with `builtins.tryEval` so removed upstream HM options do not crash projection.
- Modules that legitimately set another module's option must list that
  dependency in `checks/module-independence-sweep.nix` (and `explicitDeps` in
  their own test).
- These checks prove evaluation-time surface isolation only; runtime activation
  scripts, live systemd units, and generated config syntax still require
  targeted build-time `checks` or runtime verification.
