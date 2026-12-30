---
name: testing
description: Use when writing or running tests, flake checks, pre-commit hooks, or validating a change in this repository.
---

# Testing

Follow these ADRs; to change a decision, supersede its ADR:

- [Auto-discovered module test suites in flake checks](../../../docs/adr/0006-auto-discovered-module-tests.md)
- [Two-layer module independence validation](../../../docs/adr/0007-two-layer-module-independence-validation.md)
- [On-demand macOS testing on dev-mac over Tailscale](../../../docs/adr/0021-hybrid-macos-testing-and-ci.md)
Suite contract and current suites: [checks/README.md](../../../checks/README.md).

## Rules

- Give every new module and custom script a suite in
  `<module>/tests/default.nix`, covering enable and disable independence and
  runtime or unit behavior.
- A suite returns only `systems`, `assertions` (booleans) and `checks`
  (derivations). Accept unused arguments with `...`.
- Under Home Manager modules, put `tests/` only beside a `default.nix`.
- Keep checks deterministic: no network, live services, user credentials or
  host mutation.
- Register static checks as pre-commit hooks; CI already runs `prek run -a`.
- Test independence with `checks/module-independence-eval.nix`, and test enabled
  behavior separately: a module that contributes nothing also passes. The
  `module-test-harness` hook enforces the harness; never add to its exceptions.
- Test skill assets in the installed layout (Nix store file and directory
  symlinks), following `checks/skillspector/tests`.
- Set `PYTHONDONTWRITEBYTECODE=1` when running a skill's Python tests.
- Mark Linux-only suites with `systems = ["x86_64-linux" "aarch64-linux"]` (or
  `lib.platforms.linux`) and darwin-only suites with
  `systems = ["aarch64-darwin"]`. List Linux-only Home Manager modules in
  `checks/module-independence-sweep.nix` so darwin isolation stays green.
- Changes touching shared modules should run `make test/all` when `dev-mac` is
  reachable, or report that macOS runtime checks were deferred until `dev-mac`
  is available (after running `isolated-modules.py aarch64-darwin` and darwin
  check evals on Linux). Darwin-only changes require `make check/darwin` on
  `dev-mac` when deploying/verifying on the Mac.

## Commands

```sh
nix develop -c prek run -a
nix develop -c make hm/generate
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link
nix develop -c nix build --no-link .#checks.x86_64-linux.isolated-shell-tools-ls
nix develop -c make check/darwin
nix develop -c make test/all
```

- Build affected packages and configurations only; `make host/generate` or
  `make falcon/generate` for host changes.
- Before changing a setting in a shared host file, find the hosts that import it.
  Put a value meant for one host in that host's configuration, then evaluate the
  option on each importing host.
- Do not run apply targets unless asked.
- A build proves neither commands, permissions, listeners nor MCP handshakes.
  Smoke-test where safe, and report what stays untested. For user services,
  follow the `verify-live` skill.

## Keeping module-test evaluation lean

Evaluation, not derivation builds, dominates `module-tests` CI time (`nix-3jw`:
moving builds to a separate runner did not pay off because eval alone took most
of the run). Keep suites lean when writing or reviewing them:

- **One real home for integration**: evaluate a real host (`vince@v`,
  `vince@dev-mac`) at most once per suite for host defaults, installed files
  (`home-files`), and runtime/script checks.
- **Focused fixtures or pure tests for variants**: put option matrices, selector
  rules, service metadata, and disable/independence variants on a minimal
  `homeManagerConfiguration` importing only the participating modules (matching
  `checks/module-independence-sweep.nix`), or pure Nix tests when no Home
  Manager evaluation is needed. Calling `extendModules` on a full host per
  scenario multiplies evaluation cost (Atuin, skill collections, and Rex each
  cut marginal eval by ~90%—from 20–50s to 1–5s—by moving variants off full
  hosts).
- **Keep real integration and safety coverage**: preserve installed-file/symlink
  layout checks, enable/disable independence (both directions between
  collaborating modules), local-only/security defaults, fail-closed checks
  (e.g. unsafe links), and script/runtime checks.
- **Check representative upstream registrations**: assert key upstream entries
  plus per-entry validity loops rather than exact upstream counts that break
  when upstream adds valid items. Skip fixture rewrites when a suite is already
  cheap.
- **Measure evaluation separately from builds**: time `drvPath` evaluation with
  `--offline --option eval-cache false` on the same host and base commit. Use
  standalone `NIX_SHOW_STATS=1` (CPU and value/thunk counts, less noisy under
  load) alongside the per-check marginal trace across `module-*` checks (note
  shared values are charged to the first consumer alphabetically):

```sh
nix develop -c nix eval --offline --option eval-cache false --raw \
  .#checks.x86_64-linux --apply 'c: let
    names = builtins.filter
      (n: builtins.match "module-.*" n != null && n != "module-tests")
      (builtins.attrNames c);
  in builtins.deepSeq (map (n: builtins.trace n c.${n}.drvPath) names) "ok\n"'
```

## Flake release updater

Run its offline tests as
[its test README](../../../scripts/flake-release-updater/tests/README.md) says.
