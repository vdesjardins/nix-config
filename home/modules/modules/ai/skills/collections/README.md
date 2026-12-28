# Curated engineering skills

One module selects portable skills from three pinned repositories. It does not
install plugin hooks, slash-command wrappers, personas, auto-updaters, or workflow
routers. Original instructions are not rewritten. Repository instructions,
permission boundaries, Nix validation, and Jujutsu conventions remain authoritative.

## Defaults

The reusable `modules.ai.skills.collections` module is disabled by default with
empty selections. The AI tools role enables this selection when that role is on:

| Collection | Selected skills | Required companions |
| --- | --- | --- |
| `mattpocock` | `diagnosing-bugs`, `codebase-design`, `improve-codebase-architecture`, `grill-with-docs`, `prototype`, `retro`, `to-questionnaire`, `handoff`, `wayfinder`, `wizard`, `to-spec`, `to-tickets`, `implement-spec`, `implement`, `triage`, `research`, `ask-matt` | `grilling`, `domain-modeling`, `writing-for-agents` |
| `pstack` | `why`, `benchmark-checklist`, `how`, `unslop`, `bro`, `ketchup`, `ketchup-video`, `teach`, `technical-writing`, `blast-radius`, `tdd`, `correct`, `sharpen`, `reframe`, `in-your-own-words`, `create-verification-skill`, `maintain-verification-skill`, `create-formal-verification-skill`, `maintain-formal-verification-skill`, all 24 `principle-*` skills | `how`, `why`, `unslop` are required by `teach`, `technical-writing`, and `blast-radius` and deduplicated; `ketchup` requires `bro`, and `ketchup-video` requires both; `create-formal-verification-skill` requires `maintain-formal-verification-skill` and `statechart` |
| `addy` | `source-driven-development`, `security-and-hardening` | Security is required by source-driven development and deduplicated |

That is 62 explicit selections and 66 installed skills. All 24 principles are
explicit-only. Selecting `principle-explain-the-number` on its own also installs
`benchmark-checklist`, so its local skill link works.

The verification creators require their respective maintenance skills; the formal
creator also requires `statechart`, which is installed automatically as a
required companion. `typescript-best-practices` is deliberately excluded. The
verification creator ships a three-file feature-map example. Statechart includes
a TypeScript CLI, Lean and TLA+ helpers, and reference material (the unused
upstream `scripts/test` corpus is pruned and static SkillSpector false positives
in `scripts/ir.ts` and `scripts/run.ts` are patched in
`packages/pstack-skills/package.nix`, passing the pinned scanner with `CAUTION`).
Installation does not run these tools. On invocation they can launch
subprocesses and obtain external toolchains; use trusted project inputs and
review network access before running them.

Browse the audited catalog without fetching or installing anything:

```sh
catalog=home/modules/modules/ai/skills/collections/catalog.nix
nix develop -c nix eval --json --file "$catalog"
```

`to-spec`, `to-tickets`, `implement`, `implement-spec`, and `triage` expect each
repository to describe its issue tracker (upstream's "Other" option covers
beads), normally in `docs/agents/issue-tracker.md`. Upstream's
`setup-matt-pocock-skills` writes that file but is not installed. `implement` and
`implement-spec` also call `tdd`, which the pstack selection provides, and
`code-review`, which this module does not install. `ask-matt` names further
skills that are not installed, and its `tdd` and `teach` resolve to the pstack
skills.

## Select another skill

For example, keep only the explanation and measurement skills from pstack:

```nix
roles.ai.tools.skills.collections.selections.pstack = [
  "why"
  "benchmark-checklist"
  "how"
];
```

Each collection has its own role option, so changing pstack does not replace the
Matt or Addy defaults. Use an empty list to omit a collection. Set
`roles.ai.tools.skills.collections.enable = false` to disable the whole feature.

Without the role, enable the module and supply selections explicitly:

```nix
modules.ai.skills.collections = {
  enable = true;
  selections.mattpocock = ["diagnosing-bugs"];
  selections.pstack = ["why"];
};
```

Do not configure the role and module selections separately unless you intend
Home Manager to merge their list definitions.

For a skill not yet in `catalog.nix`:

1. Check that it exists at the pinned package revision. Audit its instructions,
   external actions, tool assumptions, and local resource paths.
2. Add its collection entry with `path` relative to the upstream repository.
3. Add same-collection `requires` names for mandatory skill invocations. Audit
   those entries too. Optional conceptual cross-references need not be installed.
4. Add the skill to the selection and rerun validation.

Unknown names fail evaluation. Required companions are expanded transitively,
cycles terminate, and duplicate discovery names from different collections fail
rather than silently choosing a provider. Frontmatter names must match entries.
Existing modules claiming the same Home Manager file path also cause a conflict;
unmanaged/project-local skills still require checking the agent's diagnostics.

## Discovery and resources

The source packages preserve each complete repository and its license. The
selected bundle copies only chosen skill directories and companions, including
local scripts and references, and includes collection licenses and `manifest.json`.
The bundle validates local Markdown links at build time (excluding fenced
examples), plus important prose-only resource paths. A link may leave its skill
only to reach a declared, installed companion from the same collection. For
example, `ketchup` can link to `../bro/SKILL.md` because it requires `bro`.

The module owns its contributions for enabled agents:

| Agent | Discovery directory |
| --- | --- |
| Pi | `~/.pi/agent/skills/` |
| Claude Code | `~/.claude/skills/` |
| Codex | `~/.agents/skills/` |
| OpenCode | `$XDG_CONFIG_HOME/opencode/skills/` |
| Antigravity | `~/.gemini/antigravity-cli/skills/` |

Removing a selection removes its links on the next activation, unless another
selection requires it. Disabling the feature removes its owned links and resource
entries without disabling agents. Shared discovery conventions can expose Codex's
`.agents/skills` links to other agents too. Pi deduplicates identical real paths.

In Pi, invoke explicit-only skills with `/skill:<name>`, for example
`/skill:improve-codebase-architecture`. Its upstream report template loads
Tailwind and Mermaid from CDNs when opened. Upstream `disable-model-invocation`
flags are preserved.
Where upstream says to call a `Skill` tool, use the host's skill-loading equivalent
(read the named companion's `SKILL.md` in Pi). Subagent-based optional paths need
an appropriate extension or sequential execution. Installing skills does not
provide subagent tools or model credentials.

## Updates and validation

Sources are pinned in `packages/mattpocock-skills/package.nix`,
`packages/pstack-skills/package.nix`, and `packages/addy-agent-skills/package.nix`.
Update only the requested collection's revision and hash. Re-audit selected
instructions and dependencies after updating; compute hashes through targeted
`nix build` failures. No flake input update is needed.

`tests/default.nix` registers this suite with automatic flake-check discovery.
The `module-tests` aggregate runs contribution/resolver assertions, checks the
installed link layout, builds the resource-validated bundle, and runs Pi's loader
smoke test. CI runs the x86-64
Linux aggregate; Apple Silicon macOS checks are also exposed by the flake.
See [the test guide](../../../../../../checks/README.md) to add another suite.

From the repository root:

```sh
nix develop -c nix build \
  .#mattpocock-skills .#pstack-skills .#addy-agent-skills --no-link
nix develop -c make hm/generate
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link
nix develop -c prek run -a
```

Run only the selection and companion rules, which need no Home Manager
evaluation; `[]` means no failed tests:

```sh
nix develop -c nix eval --impure --expr '
  let f = builtins.getFlake (toString ./.);
  in import ./home/modules/modules/ai/skills/collections/tests/resolve.nix {
    inherit (f.inputs.nixpkgs) lib;
  }'
```

Disable and agent independence use a minimal Home Manager fixture in
`tests/module.nix`; default installation is checked on one full home.

For Pi's actual loader, obtain the bundle path and pass the installed Pi
`dist/core/skills.js` module path as the first argument. This uses temporary
symlinks, does not modify your active configuration, and makes no model calls:

```sh
bundle=$(nix develop -c nix eval --raw '.#homeConfigurations."vince@v".config.modules.ai.skills.collections.bundle.outPath')
tests=home/modules/modules/ai/skills/collections/tests
nix develop -c node "$tests/pi-discovery.mjs" "$PI_SKILLS_LOADER" "$bundle"
```

The Pi smoke test uses the default selection. It checks discovery, duplicate-path
deduplication, explicit-only flags, and loading a local design reference. These
checks do not prove that a model will follow each workflow. Exercise skills in a
real agent session before relying on automated or high-impact work.
