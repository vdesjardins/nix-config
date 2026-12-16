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

## Run

```sh
# All discovered suites supported on this platform:
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link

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

`.github/workflows/test.yaml` runs the x86-64 Linux aggregate on pushes and pull
requests targeting `main`. Other systems have their own flake checks but are not
run by that Linux CI job. Existing package `passthru.tests` discovery is unchanged.

## Current suites

- Agent telemetry: exporter configuration for Codex and OpenCode, Claude's
  tracing/privacy defaults, and module disable/independence assertions against
  the `vince@v` integration fixture (x86-64 Linux).
- Spotifyd: Linux configuration assertions against the `vince@v` integration
  fixture, including pre-start readiness, retries, and enable/disable behavior.
- Skill collections: resolver and Home Manager contribution assertions,
  build-time resource validation, and Pi's actual skill loader. Supported on
  x86-64 Linux (`vince@v`) and Apple Silicon macOS (`inf10906@FCV4TW0H2P`). These
  are integration fixtures, not every user's configuration.
- SkillSpector: `checks/skillspector/tests` exercises the same scanner builder
  used by `make hm/generate`, including collection directories, file-composed
  skills, shared aliases, unsafe links, and the absence of activation scans.
  Inspect `result/home-path/share/skillspector/report.txt` after a build for
  verdicts and partial-inspection notices; activation does not retry them.
- The discovery runner: entrypoint selection, skipping unsupported suites and
  nested fixtures, registration of script checks, and rejection of failed or
  non-boolean assertions.

Live readiness/mDNS probes and reboot testing remain manual. Successful checks
prove the tested contracts, not complete runtime integration or model behavior.
