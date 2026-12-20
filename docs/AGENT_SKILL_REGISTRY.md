# Agent Skill Registry

AI agent skill installation is decoupled through a neutral Home Manager registry
(`home/modules/modules/ai/registry/default.nix`). Agent modules register where
they discover skills, skill providers register what they supply, and the
registry renders `home.file` and `xdg.configFile` links once without any
cross-module `enable` reads.

## How It Works

- **Agent targets** (`modules.ai.registry.targets.<id>`) declare a discovery
  root relative to `$HOME` (`base = "home"`) or `xdg.configHome`
  (`base = "xdgConfig"`).
- **Skill providers** (`modules.ai.registry.skills.<id>`) declare one or more
  skills with a `directory` or `file` layout and a Nix store `source`.
- **Renderer** (`modules.ai.registry`) composes every valid target and skill
  into `home.file` / `xdg.configFile` and publishes read-only absolute root
  paths in `modules.ai.registry.roots`.
- **Consumers** such as `modules.ai.tools.skillspector` read
  `config.modules.ai.registry.roots` instead of hardcoding agent paths.

Registration is inert when only one side is present: targets without skills or
skills without targets emit no files.

## Adding a New Agent Target

1. In your agent module (`home/modules/modules/ai/agents/<agent>/default.nix`),
   register the target unconditionally inside `lib.mkIf cfg.enable`:

   ```nix
   config = lib.mkIf cfg.enable {
     modules.ai.registry.targets.<agent> = {
       base = "home"; # or "xdgConfig"
       root = ".<agent>/skills";
     };
   };
   ```

2. No edits to existing skill providers or `skillspector.nix` are needed. Every
   enabled skill provider automatically installs into the new target, and
   `skillspector` automatically scans it via `modules.ai.registry.roots`.

3. Add `"ai/agents/<agent>"` to `agentModules` in
   `checks/module-independence-sweep.nix` so the isolated-module check imports
   `ai/registry` alongside your module.

4. Keep `root` a clean relative path: empty segments, `.` segments, `..`
   segments, and leading/trailing slashes fail evaluation with an assertion.

### Built-in Targets

| Agent | Option | Base | Root |
| --- | --- | --- | --- |
| Antigravity | `modules.ai.agents.antigravity.enable` | `home` | `.gemini/antigravity-cli/skills` |
| Claude Code | `modules.ai.agents.claude-code.enable` | `home` | `.claude/skills` |
| Codex | `modules.ai.agents.codex.enable` | `home` | `.agents/skills` |
| OpenCode | `modules.ai.agents.opencode.enable` | `xdgConfig` | `opencode/skills` |
| Pi | `modules.ai.agents.pi.enable` | `home` | `.pi/agent/skills` |

## Adding a New Skill Provider

Register each skill under `modules.ai.registry.skills.<id>` inside your
provider's `lib.mkIf cfg.enable` block. The attribute key `<id>` must be unique
across providers; `name` defaults to `<id>` and sets the installed directory
name (`<root>/<name>`).

### Directory Skill (Store Symlink)

Links `source` directly as `<root>/<name>`:

```nix
config = lib.mkIf cfg.enable {
  modules.ai.registry.skills.my-skill.source = "${my-packages.skill-my-skill}/skills/my-skill";
};
```

### Local Repository Skill (`recursive = true`)

For local skill directories maintained inside this repository, filter out Nix
and test files with `mkSkillSource` (`lib/skill-source.nix`) so Home Manager
and pre-commit SkillSpector scans inspect the same files:

```nix
let
  skillSource = import ../../../../../lib/skill-source.nix {inherit lib;};
in {
  config = lib.mkIf cfg.enable {
    modules.ai.registry.skills.my-local-skill = {
      source = skillSource.mkSkillSource {
        path = ./.;
        name = "skill-my-local-skill";
      };
      recursive = true;
    };
  };
}
```

`recursive = true` is valid only with `layout = "directory"` and creates a real
directory containing per-file symlinks to the Nix store.

### Single-File Skill (`layout = "file"`)

Links a single markdown file as `<root>/<name>/SKILL.md` (creating a real
parent directory):

```nix
config = lib.mkIf cfg.enable {
  modules.ai.registry.skills.my-file-skill = {
    layout = "file";
    source = ./SKILL.md;
  };
};
```

### Bundles and Collections

Register one attribute per skill (e.g., via `lib.genAttrs` or `lib.listToAttrs`)
inside the provider's enable guard. Keep non-skill integrations (packages,
commands, plugins, permissions) in the provider module as before.

### Module Independence Registration

Add your provider module path to `skillProviderModules` in
`checks/module-independence-sweep.nix` so isolated-module checks include
`ai/registry` as an explicit dependency. Do not read sibling
`config.modules.ai.agents.*` options from a skill provider.

## Validation and Constraints

- **Collision detection:** Registering two different skill IDs that resolve to
  the same absolute `<root>/<name>` slot fails Home Manager evaluation with an
  assertion naming both providers, including across `home` and `xdgConfig`
  targets that resolve to the same directory or across `file` and `directory`
  layouts.
- **Name validation:** `name` must be a single path component (no `/`, `.`, or
  `..`).
- **Build-time security scanning:** `modules.ai.tools.skillspector` reads
  `modules.ai.registry.roots`, stages immutable Nix store sources in isolation,
  and rejects unsafe/escaping links or `DO_NOT_INSTALL` findings at build time.
  Home Manager activation does not scan skills.
- **Automated tests:** Add module tests in `<module>/tests/default.nix`. See
  `home/modules/modules/ai/registry/tests/default.nix` and
  `checks/skillspector/tests/default.nix` for reference patterns.

## Compatibility Changes

Migrating from hardcoded per-agent links to `modules.ai.registry` introduced
the following intentional behavior changes (documented in detail in
[AGENT_SKILL_INSTALL_MATRIX.md](AGENT_SKILL_INSTALL_MATRIX.md)):

- **OpenCode root (`D1`, `D13`):** All providers now install under
  `$XDG_CONFIG_HOME/opencode/skills` (plural) and are gated on
  `modules.ai.agents.opencode.enable`. The legacy singular `opencode/skill`
  path is no longer written or symlinked; Home Manager removes its old managed
  links on activation while leaving unmanaged files untouched.
- **Pi gating (`D2`):** Pi skill links under `~/.pi/agent/skills` are now gated
  on `modules.ai.agents.pi.enable` for all providers. Disabling Pi removes its
  skill links cleanly.
- **`tmux` skill path (`D3`):** Pi and OpenCode now link the nested
  `skills/tmux/skills/tmux` directory containing `SKILL.md`, matching Claude
  Code, Codex, and Antigravity.
- **Stricter collision checks (`D11`):** Duplicate skill registrations targeting
  the same absolute slot now fail with a registry assertion naming both
  providers.
- **SkillSpector roots (`D12`):** `skillspector` derives its scan roots from
  `modules.ai.registry.roots` rather than a hardcoded list. The transitional
  `opencode/skill` and unmanaged `.codex/skills` roots are no longer scanned at
  build time because no Home Manager module writes them.
