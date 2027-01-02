# Automatically discovered module tests

The flake recursively discovers `tests/default.nix` suites in the repository.
No flake or CI registry needs updating when a suite is added. Hidden directories,
`node_modules`, and directory symlinks are skipped. Discovery stops inside each
suite's `tests/` directory, so helpers and nested fixtures are not registered.

## Add a suite

Place this in a feature's `tests/default.nix`:

```nix
{pkgs, ...}: {
  # Optional: omit to run on every supported flake system.
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    example = 1 + 1 == 2;
  };

  # Optional: build-time script checks or existing test derivations.
  checks.smoke = pkgs.runCommand "example-smoke" {} ''
    test 2 -eq 2
    touch $out
  '';
}
```

For Home Manager suites, place `tests/` inside a module directory that already
has a `default.nix`. Home Manager module discovery stops at that file; a
`tests/default.nix` under a grouping directory without its own `default.nix`
would otherwise be imported as a Home Manager module.

Suites receive `flake`, `pkgs`, `lib`, and `system`. Accept unused arguments with
`...`. The result may contain only `systems`, `assertions`, and `checks`, and must
contain at least one assertion or check on supported systems. Assertions must be
booleans; script checks must be derivations. Unsupported suites' assertion and
check bodies remain unevaluated.

Import helper files from the entrypoint. A `tests.nix`, `tests/module.nix`, Python
file, or JavaScript file is not independently runnable by this convention. Wrap
scripts in a derivation under `checks`, declaring their tools and fixture inputs.
Keep checks deterministic: no live services, user credentials, network access,
or host mutations. Source fetches for declared dependencies use Nix's normal
fixed-output fetchers, not network calls from the tests themselves.

## Differential Home Manager independence check

Home Manager module suites must use this check; the `module-test-harness` hook
enforces it, except for the older suites in
`checks/module-test-harness-exceptions.txt`.

Import `checks/module-independence-eval.nix` with the suite's `flake` and
`system` (Linux or Darwin). For example, from `<module>/tests/default.nix`:

```nix
{flake, system, ...}: let
  helper = flake.outPath + "/checks/module-independence-eval.nix";
  harness = import helper {inherit flake system;};
  result = harness.checkModule {
    name = "demo";
    module = ../default.nix;
    optionPath = ["modules" "demo"]; # parent of enable
  };
in {
  assertions.independent = result.ok || throw (builtins.toJSON result);
}
```

`explicitDeps` lists modules imported in every phase (e.g. consumer interfaces).
The harness compares that baseline against importing the target at its default,
evaluates it enabled with optional `extraEnableConfig`, then forces it disabled
while keeping that configuration. Import and disable must leave no differences.
Violations identify isolation failures or added/removed entries by field.
Some Nix errors (e.g. missing attributes) abort directly; use `--show-trace`.

The surface compares package names, systemd unit names, XDG and home file keys,
and enabled program/service names, not whole configurations or file contents.
Use `extraProjection = cfg: { bindings = builtins.attrNames ...; };` to add
named lists of strings for other observable registrations. Test specific enabled
behavior separately: a module that never contributes anything can pass.

## Run

```sh
# All discovered suites supported on this platform:
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link

# Darwin checks on dev-mac over Tailscale (or locally on Darwin):
nix develop -c make check/darwin

# Both Linux and Darwin test suites:
nix develop -c make test/all

# List individual module and package checks:
nix develop -c nix eval --json .#checks.x86_64-linux --apply builtins.attrNames

# All flake checks, including lint and package passthru tests:
nix develop -c nix flake check
```

Each suite produces checks named `module-<repository-path>-assertions` and
`module-<repository-path>-check-<name>`, replacing path separators with hyphens.
Path-name collisions fail rather than overwriting a suite. The aggregate links
all discovered checks into one output. Assertion outputs contain their results
as JSON; failures name the suite and failed assertions.

`.github/workflows/test.yaml` runs the `x86_64-linux` aggregate on
`ubuntu-latest` on pushes and pull requests targeting `main`. Run the
`aarch64-darwin` checks (`checks.aarch64-darwin.module-tests`,
`checks.aarch64-darwin.darwin-dev-mac`, and `isolated-modules.py aarch64-darwin`)
on `dev-mac` via `make check/darwin` or `make test/all`. Existing package
`passthru.tests` discovery is unchanged.

## Current suites

- Agent telemetry: exporter configuration for Codex and OpenCode, Claude's
  tracing/privacy defaults, and module disable/independence assertions against
  the `vince@v` integration fixture (x86-64 Linux).
- Spotifyd: Linux configuration assertions against the `vince@v` integration
  fixture, including pre-start readiness, retries, and enable/disable behavior.
- Skill collections: selection and companion expansion in pure resolver tests;
  disable and agent independence plus the installed link layout on a minimal
  Home Manager fixture; default installation, resource validation and Pi's actual
  skill loader on one full home. Supported on x86-64 Linux (`vince@v`) and Apple
  Silicon macOS (`inf10906@FCV4TW0H2P`). These are integration fixtures, not every
  user's configuration.
- SkillSpector: `checks/skillspector/tests` exercises the same scanner builder
  used by `make hm/generate`, including collection directories, file-composed
  skills, shared aliases, unsafe links, and the absence of activation scans.
  Inspect `result/home-path/share/skillspector/report.txt` after a build for
  verdicts and partial-inspection notices; activation does not retry them.
- Private leaks: synthetic session ID, private key and home path fixtures for
  the `private-leaks` hook.
- The discovery runner: entrypoint selection, skipping unsupported suites and
  nested fixtures, registration of script checks, and rejection of failed or
  non-boolean assertions.

### Isolated Home Manager sweep

`checks/module-independence-sweep.nix` uses the same discovery helper as
`homeModules.default`, rooted at reusable modules rather than roles. Each
`isolated-*` check runs the shared harness against one module: evaluation of
its observable surface must succeed, importing it disabled must match the
empty baseline, and forcing it off after enablement must restore the baseline.
Run one without evaluating its siblings:

```sh
nix develop -c nix build --no-link .#checks.x86_64-linux.isolated-shell-tools-ls
```

The sweep file lists platform restrictions, the option-only `home` module,
its explicit consumers, and the historical `awscli2` option spelling. New
modules participate by default. An undeclared sibling dependency is a finding,
not grounds to import all modules or silently skip an evaluation failure.
The `isolated-modules` pre-commit hook evaluates the affected modules on the
host platform. Changes to the harness, discovery or hook runner select the
whole sweep; the existing GitHub Actions `prek run -a` runs it on Linux.
A small selection is evaluated in one Nix process. Larger selections use one
name-only manifest, then evaluate groups of eight with two workers. Identical
ordered dependency lists share their projected empty baseline inside each
process. Per-module baseline, enabled and forced-disabled evaluations remain
separate. Set `ISOLATION_WORKERS=1` for memory-constrained machines; use
`ISOLATION_BATCH_SIZE` to tune the number of modules per evaluator. Per-module
`nix eval` checks remain available for reproducing individual failures.
Each module gets a separate evaluator so a hard error does not hide later
failures. These checks do not build the user configuration.

Live readiness/mDNS probes and reboot testing remain manual. Successful checks
prove the tested contracts, not complete runtime integration or model behavior.
