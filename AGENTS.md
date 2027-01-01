# AGENTS.md

## Commands and Validation

Run builds, linters, and project scripts through `nix develop -c <command>`.
File inspection and version-control commands do not require the development shell.

- Build user configuration: `make hm/generate`
- Build system configuration: `make host/generate`
- Apply user configuration: `make hm/apply`
- Apply system configuration: `make host/apply` (this machine only; deploy falcon
  with `make falcon/apply`)
- Deploy to `dev-mac`: `make dev-mac/apply` (system), `make dev-mac/hm-apply`
  (Home Manager only); see [dev-mac deploy](docs/DEV_MAC_APPLY.md)
- Build a package: `nix build '.#<package>'`
- Run Darwin checks on `dev-mac`: `make check/darwin`
- Run Linux and Darwin test suites: `make test/all`
- Lint and format: `prek run -a`
- Update packages when requested: `./infra.nu nix-update`

Register static checks as pre-commit hooks. The existing CI workflow runs
`prek run -a`; reuse it rather than adding a separate action.

After code changes, run `prek run -a`, inspect any auto-fixes, and rerun until it
passes. Report checks you cannot complete. Follow `.editorconfig` and the
pre-commit configuration; these are authoritative for formatting and linting.
Prefer targeted validation of affected packages and configurations. A build does
not prove runtime integration works; report what was actually tested. For
changes touching shared modules or darwin, run `make check/darwin` /
`make test/all` when `dev-mac` is reachable (or report that macOS checks were
deferred until testing/deploying on `dev-mac`).

New modules and custom scripts/CLIs must include automated tests in
`<module>/tests/default.nix` (automatically discovered by the flake; see
`checks/README.md`), covering both Nix module assertions (enable/disable
independence) and runtime or unit behavior. Home Manager module suites must
test independence with `checks/module-independence-eval.nix`.

When changing skill assets or skill validation, test the installed layout with
Home Manager/Nix-store file and directory symlinks as well as regular source
files. Assert actual content inspection and fail-closed unsafe-link handling in
isolated fixtures using the build-time checks in `checks/skillspector/tests`.
Home Manager activation does not scan skills.

When running a skill's Python tests directly, set `PYTHONDONTWRITEBYTECODE=1`:
a leftover `__pycache__` in the skill directory makes the SkillSpector hook
report `CRITICAL`.

## Boundaries

- Do not run apply targets unless requested.
- Leave changes unstaged and uncommitted for review. Do not stage, commit, push,
  or open or update a PR (including a draft) without explicit approval for that
  step or workflow. Finishing a ticket or receiving PR wording is not approval
  to publish. Do not describe or rearrange VCS changes unless requested.
  Read-only VCS commands and automatic Jj snapshots are allowed.
- Do not update flake inputs unless requested; prefer targeted updates to avoid
  unrelated upstream changes.
- Compute package hashes using targeted `nix build` errors, not `nix flake check`.
- When API or CLI behavior is uncertain, verify it against authoritative upstream
  documentation or source for the pinned version.

## Repository Conventions

- Reserve code comments for constraints or decisions a reader cannot infer
  from the implementation.

- Prefer an upstream Home Manager module (`programs.*`, `services.*`) from the
  pinned input over custom implementation; wrap it and add only what it lacks.
- Home Manager reusable modules live in `home/modules/modules/`; roles group
  modules under `home/modules/roles/`.
- Home Manager modules, packages in `packages/`, and overlays in `overlays/` are
  automatically discovered by `flake.nix`.
- Verify new files are visible to the flake source. In Git, validate with a
  `path:` flake reference when checks need untracked files, or ask before
  staging. In Jj, verify the working change tracks the files.
- Extract substantial non-Nix code (e.g., Python, shell, JS/TS scripts) into
  standalone files rather than embedding them inline in `.nix` files, so they
  get proper syntax highlighting and pre-commit linting/formatting.
- A Home Manager switch starts only user units wanted by an active `.target`.
  Also list `default.target` in `WantedBy` for a unit that follows a service,
  or it stays stopped while that service keeps running.
- `niri msg` reads a numeric workspace name such as `10` as an index. From
  scripts, look up the current index on the right output, or send the workspace
  id over `NIRI_SOCKET`.
- Dagu steps do not inherit the service environment. A variable set on
  `systemd.services.dagu` reaches a step only if
  `DAGU_ENV_PASSTHROUGH_PREFIXES` covers it.

## Upgrade Follow-ups

Mark work that waits on an upgrade with a comment the nix-update workflow can
detect:

```text
# WAITING(<package> >= <version>): <what to do>
```

Omit `>= <version>` when the needed version is unknown, and use the file's
comment syntax. Remove the marker when the work is done. Label every bead for
work waiting on an upgrade `upgrade-followup`, including beads filed by hand;
check `bd list --label upgrade-followup --all` before filing to avoid duplicates.

## Area Skills

Read the matching skill before changing an area:

- Modules, roles, services: `.agents/skills/modules/SKILL.md`
- Nix style and packaging: `.agents/skills/nix-style/SKILL.md`
- Tests and checks: `.agents/skills/testing/SKILL.md`
- Agents, skills, MCP servers: `.agents/skills/agents-mcp/SKILL.md`
- Window managers, keybindings, terminals:
  `.agents/skills/desktop/SKILL.md`
- The falcon server: `.agents/skills/falcon/SKILL.md`
- Verify Falcon alert delivery: `.agents/skills/verify-falcon-alerting/SKILL.md`
- Updaters, Dagu workflows, CI: `.agents/skills/automation/SKILL.md`
- Proving a user service on the running system:
  `.agents/skills/verify-live/SKILL.md`

ADRs linked from a skill are binding. Before reporting a change as done, check
the diff against each matching skill and its ADRs, and say which you checked.

The `project-skills` hook fails when a skill names a path that no longer exists
or a module README is linked from no skill.

## Module Independence

- Keep reusable Nix modules independent. Each module owns its feature's
  configuration and integrations, guarded by its enable option.
- Do not use another feature's configuration or generated files as an implicit
  source of truth. Put shared definitions in neutral helpers, and compose
  features through roles or explicit interfaces.
- Disabling a module must remove its owned contributions without breaking
  unrelated modules. Validate disable behavior and independence when changing
  cross-module integrations.
- Set inert cross-module options (e.g., `keybindings`, `settings.*`)
  unconditionally inside your own `lib.mkIf cfg.enable` rather than guarding on
  the target module's `enable`; let the owning module gate side effects. Only
  guard on a target's `enable` for always-active sinks (`home.packages`,
  `systemd.user.services`).
- Do not hardcode knowledge of sibling tools or agents inside a consumer module
  or its scripts. Declare an explicit registration option on the consumer module
  (e.g., `agents.<name> = { command; promptArgs; }`) and have each provider
  module register itself unconditionally inside its own `lib.mkIf cfg.enable`
  block, so disabling a provider cleanly unregisters it.
- A module that sets another module's option must list that module in its
  dependencies in `checks/module-independence-sweep.nix`, as well as in the
  `explicitDeps` of its own test.

## Documentation

Route documentation by **scope** first: cross-repo rules live globally in Home
Manager AI skills/instructions under `home/modules/modules/ai/`; repo-specific
rules live in this repository.

- **Architectural decisions (why):** `docs/adr/NNNN-<slug>.md` — one global
  folder; each ADR names its `area` in frontmatter so skills can link to it.
  Follow [docs/adr/TEMPLATE.md](docs/adr/TEMPLATE.md) and record only
  hard-to-reverse, non-obvious trade-offs.
- **Per-area agent rules (how):** `.agents/skills/<area>/SKILL.md` — concise
  imperatives for an area; link to `docs/adr/` for rationale.
- **Repo-wide commands and boundaries:** `AGENTS.md` — always-loaded essentials
  and context pointers only.
- **Module READMEs:** keep only non-guessable facts absent from the module's
  Nix options and code.
- **Knowledge, runbooks, research, and history:** Obsidian vault (`notes/`) via
  the global `knowledge-base` skill — one note per concept, flat YAML
  frontmatter, and `[[wikilinks]]`. Keep long-form prose and one-off
  audits/specs in the vault rather than `docs/`.

## Bootstrap Guides

Consult the applicable guide and a similar existing implementation when adding
a package, module, or MCP server:

- [Nix packages](docs/NIX_PACKAGE_BOOTSTRAP.md), including required upstream-flake
  and newer-input checks before adding a custom derivation. Always check whether
  an upstream repository provides its own `flake.nix` when a package is not
  found in `nixpkgs` or existing flake inputs.
- [Home Manager modules](docs/HM_MODULE_BOOTSTRAP.md)
- [AI agent registry](docs/AI_AGENT_REGISTRY.md) (skills and MCP servers)
- [MCP integration](docs/MCP_BOOTSTRAP_GUIDE.md)
- [SkillSpector patching](docs/SKILLSPECTOR_PATCHING.md)

## Commit Policy

Load and follow the `conventional-commits` skill (including its
`validate_commit_msg.py --no-emoji` draft check) before creating or amending
commits. Explain WHY, not just WHAT. Commit messages are also checked by
`commitizen`, and the entire message (subject, body, and footers) must stay
emoji-free.

## Issue Tracking

Use the `beads` skill (`bd`) for task tracking in this repository.
