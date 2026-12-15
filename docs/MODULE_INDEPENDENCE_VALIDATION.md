# Machine-Enforced Validation of Nix Module Independence

> Research and design document for Beads issue `nix-nxa`.
> Companion non-production PoC: [docs/poc/module-independence/](poc/module-independence/).

## 1. Executive Summary

This repository currently relies on prose guidelines in `AGENTS.md` and
[docs/HM_MODULE_BOOTSTRAP.md](HM_MODULE_BOOTSTRAP.md) to keep reusable Home
Manager modules independent. Prose alone drifts as modules grow.

This document defines a **two-layer, machine-enforced validation architecture**
that fits the repository's existing flake check runner
([checks/module-tests.nix](../checks/module-tests.nix)) and `prek` pre-commit
pipeline without introducing a heavy custom framework or mislabeling heuristics
as formal proofs:

1. **Layer 1 — Fast AST Static Check (`tree-sitter-nix` via `prek`)**:
   Catches syntactic coupling patterns (reads of `config.xdg.configFile` /
   `config.home.file` and undeclared `config.modules.<other>` reads) in
   milliseconds on staged/changed files, using the `tree-sitter` +
   `tree-sitter-nix` grammar already packaged in `devShells.default`
   ([flake.nix](../flake.nix)).
2. **Layer 2 — Differential Nix Evaluation Harness (`homeManagerConfiguration` +
   `extendModules`)**:
   Evaluates reusable Home Manager modules in isolation (plus declared explicit
   dependencies) across `emptyBaseline`, `baseline` (`enable = false`),
   `enabled` (`enable = true`), and `disabled` (`enable = lib.mkForce false`),
   comparing **normalized observable surfaces** (`packages`, `systemdServices`,
   `xdgConfigFiles`, `homeFiles`, `enabledPrograms`, `enabledServices`, plus
   optional interface projections).

A working non-production PoC in
[docs/poc/module-independence/](poc/module-independence/) demonstrates both
layers against real repository modules (`tokscale`, `waybar`) and four
controlled fixtures (compliant explicit dependency, missing enable guard,
dangling unit on disable, and implicit generated-file dependency).

---

## 2. Repository Inventory and Module Contracts

Not all Nix modules in this repository share one contract. Enforcement must
distinguish them explicitly:

| Category | Location | Count | Discovery / Import | Contract |
| :--- | :--- | ---: | :--- | :--- |
| Reusable Home Manager modules | `home/modules/modules/` | 170 | Auto-imported via `lib.my.mapModulesRecursive'` in `lib/home.nix` and `flake.nix` (`homeModules.default`) | **Opt-in (`enable = false` default)**, guarded by `lib.mkIf cfg.enable`, owns its contributions, clean disablement, platform-gated |
| Home Manager roles | `home/modules/roles/` | 37 | Auto-imported alongside `home/modules/modules/` | **Composition layer**: groups reusable modules and sets role defaults (`lib.mkDefault`). Not subject to isolated single-module independence |
| NixOS shared host modules | `hosts/modules/linux/shared/` | 34 | Explicitly imported by host configs in `hosts/modules/linux/configurations/` | **Unconditional host composition** (e.g., `hosts/modules/linux/shared/default.nix` sets `services.openssh.enable = true` and `environment.systemPackages` directly). Not enable-gated |
| Darwin shared host modules | `hosts/modules/darwin/shared/` | 6 | Explicitly imported by `hosts/modules/darwin/configurations/` | **Unconditional host composition**. Not enable-gated |
| Auto-discovered test suites | `**/tests/default.nix` | 21 | Auto-discovered by `checks/module-tests.nix` into `checks.<system>.module-tests` | Boolean `assertions` and derivation `checks`, filtered by `systems` (`x86_64-linux`, `aarch64-linux`, `aarch64-darwin`) |

### Representative Compliant Patterns

- **Simple package module**:
  [home/modules/modules/ai/tools/tokscale.nix](../home/modules/modules/ai/tools/tokscale.nix)
  declares `options.modules.ai.tools.tokscale.enable` and guards all output
  under `lib.mkIf cfg.enable`.
- **Sub-feature + isolated test suite**:
  [home/modules/modules/desktop/extensions/waybar/default.nix](../home/modules/modules/desktop/extensions/waybar/default.nix)
  and its test suite
  [waybar/tests/default.nix](../home/modules/modules/desktop/extensions/waybar/tests/default.nix)
  construct a minimal isolated `homeManagerConfiguration` and verify
  off-by-default, enablement, sub-feature disablement, and parent disablement.
- **Explicit provider-to-consumer registration**:
  [home/modules/modules/ai/tools/hex.nix](../home/modules/modules/ai/tools/hex.nix)
  contributes to inert compositor options inside its own `lib.mkIf cfg.enable`
  block, letting the owning compositor module gate side effects.
- **Integration disablement + runtime check**:
  [home/modules/modules/shell/tools/rex/tests/default.nix](../home/modules/modules/shell/tools/rex/tests/default.nix)
  uses `home.extendModules` with `modules.shell.tools.rex.enable = lib.mkForce false`
  on `vince@v` and runs a build-time derivation (`rex config check`).

### Concrete Risky Patterns Observed in `home/modules/modules/`

1. **Cross-module `config.modules.*` reads instead of standard HM options or
   registration interfaces**:
   - `home/modules/modules/shell/zoxide/default.nix` reads
     `config.modules.shell.zsh.enable` and `config.modules.shell.nushell.enable`
     instead of built-in `config.programs.zsh.enable` /
     `config.programs.nushell.enable`. Evaluating `zoxide` in isolation fails
     with a missing-attribute error.
   - `home/modules/modules/desktop/window-managers/niri/default.nix` and
     `hyprland/default.nix` directly inspect
     `config.modules.desktop.tools.{ocr,satty,screen-recorder}.{enable,package}`
     and `config.modules.desktop.extensions.rofi.enable` instead of having those
     tool modules register into the compositor's inert `keybindings` option.
   - `home/modules/modules/desktop/editors/nixvim/default.nix` reads
     `config.modules.desktop.terminal.ghostty.enable`.
2. **Legitimate shared options**:
   - `home/modules/modules/shell/tools/ssh/default.nix` and `k9s/default.nix`
     read `config.modules.home.configDirectory` (an explicit shared option
     defined in `home/modules/modules/home/default.nix`).
3. **Legitimate generated-file inspection (documented exception candidate)**:
   - `home/modules/modules/ai/tools/skillspector.nix` inspects
     `builtins.attrValues config.home.file` to discover installed skill files.
     This must be modeled as a narrowly scoped, documented exception rather than
     a blanket exemption.

---

## 3. Formalizing Module Independence

Using the vocabulary of `codebase-design`: each reusable Home Manager module is
a **module** whose **interface** is its declared `options.modules.<cat>.<name>`
plus any explicitly declared provider/consumer options it writes to. The
**seam** is the Nix module system (`lib.evalModules`).

### Testable Invariants (Machine-Checkable)

| ID | Invariant | What It Checks | Primary Mechanism |
| :--- | :--- | :--- | :--- |
| **I1** | **Isolated Evaluation** | Importing the module (plus declared explicit dependencies) evaluates cleanly for `enable = false`, `enable = true`, and `enable = lib.mkForce false` on each supported platform. | Differential eval harness (`evalModules`) |
| **I2** | **No-Op When Disabled** | `surface(baseline)` equals `surface(emptyBaseline)`: importing the module with `enable = false` adds no packages, systemd units, config files, or enabled programs/services. | Differential eval harness |
| **I3** | **Clean Disablement (Reversibility)** | `surface(disabled)` equals `surface(baseline)`: enabling the module (and its sub-features) then setting `enable = lib.mkForce false` leaves no residual packages, units, files, or inert registrations. | Differential eval harness |
| **I4** | **No Implicit Generated-File Reads** | A module does not read `config.xdg.configFile.*` or `config.home.file.*` as a source of truth (unless explicitly allowlisted with justification). | Static AST check (`tree-sitter-nix`) + I1 |
| **I5** | **No Undeclared Cross-Module Reads** | A module does not read `config.modules.<other>.*` outside its own namespace unless `<other>` is a declared shared interface (e.g., `modules.home`). | Static AST check + I1 |
| **I6** | **Platform Safety** | Enabling a module on a non-target platform (e.g., Linux-only service on `aarch64-darwin`) does not leak Linux-only packages or systemd units. | Differential eval harness across target systems |

### Unprovable / Unchecked Properties (Residual Human Review Obligations)

No static linter or evaluation harness is a formal proof of total
noninterference. The following properties **cannot** be proved by the checks
above and remain human/runtime review obligations:

- **Runtime side effects & activation scripts**: `home.activation.*` shell
  scripts, live systemd unit execution, D-Bus/mDNS readiness, writable state
  directories, and external credentials cannot be verified by Nix evaluation
  alone; they require targeted build-time derivations (`checks.<name>`) or
  manual activation testing.
- **Semantic correctness of generated config content**: Ensuring `xdg.configFile`
  is removed on disable does not prove that the generated TOML/Lua/JSON is valid
  syntax for the upstream tool (requires tool-specific `checks` like
  `rex config check`).
- **Dynamic attribute-path construction**: Nix expressions like
  `config.${dynamicKey}` or `lib.getAttrFromPath` evade AST-level static
  pattern matching (though they are still caught by I1 if the target attribute
  is absent in isolation).
- **Semantic noninterference inside shared freeform attrsets**: Two modules
  writing different keys into `programs.zsh.shellAliases` or `home.sessionVariables`
  with conflicting runtime behavior (e.g., overwriting `$PATH` order) are not
  caught by key-presence diffing alone.

---

## 4. Comparison of Validation Approaches

| Approach | Strengths | Limitations / Nix-Specific Caveats | Verdict |
| :--- | :--- | :--- | :--- |
| **Static AST analysis (`tree-sitter-nix`)** | Fast (<1s in `prek`); catches `config.xdg.configFile` reads even when the file happens to exist in a full user config; pinpoints exact file & line. | Syntactic only (heuristic, **not a proof**); misses dynamic attrpaths, `with config;` indirection, and `mkIf` runtime semantics. | **Adopt (Layer 1)** for fast feedback in `prek`. |
| **Differential Nix evaluation (`homeManagerConfiguration` + `extendModules`)** | Uses the real Nix module system (`lib.evalModules`); catches missing `mkIf` guards, dangling sub-feature units, and undeclared `config.modules.*` reads. | Cannot evaluate arbitrary `builtins.tryEval` around missing-attribute errors (see Nix limitations below); requires normalized projections to avoid forcing derivations/functions. | **Adopt (Layer 2)** as primary semantic check. |
| **Existing Nix test frameworks (`nix-unit`, `namaka`, `nixosTest`)** | `nix-unit` is fast for pure Nix unit tests; `nixosTest` tests real Linux VM runtime behavior. | `nix-unit` adds a new flake input and duplicates `checks/module-tests.nix`; `nixosTest` is too heavy for 170 HM modules and Linux-only. | **Defer / Do not add inputs**; build on `checks/module-tests.nix`. |
| **Pairwise / property-based config matrices** | Bounds combinatorial explosion ($O(k^2)$ or curated pairs instead of $2^{170}$) for optional integrations (e.g., compositor $\times$ tool). | Full pairwise across 170 modules ($\approx 14,365$ pairs) is still too expensive for CI. | **Adopt selectively** for declared optional-integration pairs only. |
| **Proof-oriented modeling (Coq/Lean/Alloy/SMT)** | Could formally prove abstract noninterference over a simplified model of `mkIf`/`mkMerge`. | Translating Nix's lazy, untyped, overlay-driven module system into a formal model creates a massive model-to-reality gap with no enforceable benefit for dotfiles. | **Reject** for this repo. |

### Authoritative Nix Module-System Limitations (Source-Cited)

1. **`builtins.tryEval` does not catch missing-attribute errors**:
   Per the official Nix manual, `builtins.tryEval` only catches `throw` and
   `assert` failures, not general evaluation errors such as missing attributes
   or type errors
   ([Nix Manual — `builtins.tryEval`](https://nix.dev/manual/nix/stable/language/builtins.html#builtins-tryEval)).
   *Impact*: Confirmed directly in our PoC — `bad-implicit-file-dep.nix` triggers
   a hard `attribute missing` error that escapes `builtins.tryEval`. Isolated
   evaluation checks should therefore run as individual flake checks (or via a
   per-module runner) rather than swallowing errors inside one monolithic Nix
   expression.
2. **Lazy evaluation hides broken thunks unless forced**:
   `lib.evalModules` is lazy; an invalid `xdg.configFile."foo".text` expression
   is not evaluated if only `builtins.attrNames config.xdg.configFile` is
   inspected
   ([Nixpkgs Manual — Module System](https://nixos.org/manual/nixpkgs/stable/#module-system)).
   *Impact*: Our PoC explicitly forces `entry.source or entry.text or null` for
   `xdg.configFile` entries so broken file reads fail deterministically.
3. **Deprecated/removed upstream options throw when inspected**:
   Home Manager includes `mkRemovedOptionModule` / `mkRenamedOptionModule`
   entries under `programs.*` and `services.*` (e.g., `programs.gemini-cli`,
   `services.swww`). Iterating `config.programs` naively triggers `throw` or
   deprecation traces.
   *Impact*: Observable projections must guard per-attribute inspection with
   `builtins.tryEval`.
4. **`extendModules` vs. fresh `evalModules`**:
   Home Manager's `homeManagerConfiguration` exposes `extendModules` (backed by
   `nixpkgs`'s `lib.evalModules`), which is the idiomatic way to toggle
   `enable = lib.mkForce false` on top of an enabled configuration without
   duplicating base setup
   ([Home Manager Manual](https://nix-community.github.io/home-manager/)).

---

## 5. Normalized Observable Surfaces & Module Contracts

Comparing two `config` attrsets naively (`cfgA == cfgB`) fails in Nix because
`config` contains functions, unforced derivations, and infinite fixpoint
references. Instead, we project `config` onto a small, deterministic,
JSON-serializable **observable surface**:

- `packages`: sorted `lib.getName` of `config.home.packages`
- `systemdServices`: sorted `attrNames` of `config.systemd.user.services`
- `xdgConfigFiles`: sorted `attrNames` of `config.xdg.configFile` (forcing
  `source`/`text` thunks)
- `homeFiles`: sorted `attrNames` of `config.home.file`
- `enabledPrograms` / `enabledServices`: sorted `attrNames` where `enable == true`
- `extraProjection` (optional): module-specific inert registration surfaces
  (e.g., `modules.desktop.window-managers.niri.keybindings`)

### Contracts: Derive First, Declare Only What Cannot Be Derived

To avoid duplicating the entire 170-module graph:

- **Derived automatically**: A module's own namespace is derived from its path
  under `home/modules/modules/<cat>/<name>` $\rightarrow$
  `modules.<cat>.<name>`. Its default enable option is `<namespace>.enable`.
- **Optional lightweight metadata (only when needed)**: For modules with
  explicit shared dependencies (e.g., `modules.home`) or documented exceptions
  (e.g., `skillspector.nix`), declare a minimal opt-in metadata record or inline
  comment/allowlist entry with a mandatory `reason` field rather than a central
  brittle allowlist of all 170 modules.

---

## 6. Proof of Concept Verification

The non-production PoC in
[docs/poc/module-independence/](poc/module-independence/) was executed via
`nix develop -c`:

### Layer 1: Static AST Check (`static-check.py`)

```sh
FIX=docs/poc/module-independence/fixtures
nix develop -c python3 docs/poc/module-independence/static-check.py \
  "$FIX/compliant-explicit-dep.nix::modules.poc.compliant-explicit-dep" \
  "$FIX/bad-implicit-file-dep.nix::modules.poc.bad-implicit-file-dep" \
  "home/modules/modules/shell/zoxide/default.nix::modules.shell.zoxide"
```

Observed results:

- `compliant-explicit-dep.nix`: `ok: true`
- `bad-implicit-file-dep.nix`: `ok: false` — line 15
  `IMPLICIT_GENERATED_FILE_READ`
- `home/modules/modules/shell/zoxide/default.nix`: `ok: false` — lines 18–19
  `CROSS_MODULE_CONFIG_READ`

### Layer 2: Differential Evaluation Harness (`default.nix` / `eval-harness.nix`)

```sh
nix develop -c nix eval --impure --json \
  --file docs/poc/module-independence/default.nix \
  --arg flake 'builtins.getFlake (toString ./.)' \
  --apply 'x: builtins.removeAttrs x ["hardFailureCases"]'
```

Observed results:

- `repo_tokscale`: `ok: true`
- `repo_waybar` (with `music.enable = true`): `ok: true`
- `fixture_compliant_explicit_dep` (with `mock-consumer.nix`): `ok: true`
- `fixture_bad_missing_enable_guard`: `ok: false` — `NOOP_WHEN_DISABLED`
  (`packages` added `["hello"]`)
- `fixture_bad_dangling_on_disable`: `ok: false` — `CLEAN_DISABLE`
  (`systemdServices` added `["poc-dangling-helper"]`, plus `xdgConfigFiles`
  and `homeFiles`)
- `hardFailureCases.fixture_bad_implicit_file_dep`: hard Nix evaluation error
  (`attribute '"other-feature/config.toml"' missing` at line 15)

---

## 7. CI Integration & Phased Adoption Plan

### Cost-Bounded CI Strategy

- **Local / `prek` (fast, <2s)**: Run the `tree-sitter-nix` static checker on
  changed files under `home/modules/modules/`. Block new violations immediately;
  grandfather existing known violations with tracked follow-up beads.
- **PR CI (`checks.x86_64-linux.module-tests`)**: Run the reusable differential
  evaluation harness for modules that opt in (and all newly added modules).
  Evaluations are pure Nix (no derivations built unless a suite adds a build
  check), keeping runtime within seconds per module.
- **Full-sweep / Darwin cadence**: Run the full 170-module isolated-eval sweep
  in a dedicated check or scheduled job, and run Darwin-specific checks on
  `aarch64-darwin` when available.

### Phased Adoption

1. **Phase 1 — Static Guardrail in `prek`**: Promote `static-check.py` into
   `checks/` as a `prek` hook for `home/modules/modules/`, with a small,
   documented grandfather list for existing violations (`zoxide`, `niri`,
   `hyprland`, `nixvim`, `skillspector`).
2. **Phase 2 — Shared Differential Eval Helper**: Promote `eval-harness.nix`
   into `lib/` or `checks/` so any `<module>/tests/default.nix` can assert
   isolated enablement, no-op-when-disabled, and clean disablement in ~5 lines.
3. **Phase 3 — Remediate Existing Coupling**: Refactor `zoxide`, `niri`,
   `hyprland`, and `nixvim` to use standard HM options or explicit registration
   interfaces, shrinking the grandfather list to documented exceptions only.
4. **Phase 4 — Auto-Generated Isolated Eval Coverage**: Add a flake check that
   automatically runs the differential harness across all eligible reusable
   modules in `home/modules/modules/`.
