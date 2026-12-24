---
area: agents-mcp
status: accepted
date: 2026-12-23
---

# Build-time SkillSpector gate and targeted postPatch hardening

NVIDIA SkillSpector runs on every installed skill at Nix build time
(`home/modules/modules/ai/tools/skillspector.nix`) and fails the build on any
`DO_NOT_INSTALL` verdict or escaping symlink; Home Manager activation never
scans skills. Upstream skills fetched via `fetchFromGitHub` are hardened with
minimal `--replace-fail` `postPatch` substitutions in `packages/<name>/package.nix`
rather than vendoring full copies.

## Considered Options

- **Scanning during Home Manager activation** — slow, non-hermetic, and risks
  partial activations after the generation is already built.
- **Vendoring full upstream skill directories** — drifts from upstream updates
  and obscures which lines were modified for safety versus upstream behavior.
- **Global rule suppressions or allowlists** — hides real regressions when an
  upstream skill pin advances.

## Consequences

- Updating an upstream skill pin automatically rebuilds its cached
  `skillspector-<name>` derivation and breaks `--replace-fail` immediately if
  upstream changed patched text, catching stale patches at build time.
- Genuine security risks (secret exfiltration, unvalidated shell execution,
  prompt injection) must be fixed or dropped rather than reworded; `postPatch`
  is reserved for verified static false positives (e.g. template-literal parse
  limits or example paths).
- Local repository skills must be filtered with `mkSkillSource` so build-time
  and `prek` scans inspect the same files, and direct Python test runs must set
  `PYTHONDONTWRITEBYTECODE=1` because leftover `__pycache__` triggers a
  `CRITICAL` finding.
