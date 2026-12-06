{
  flake,
  homeName,
}: let
  lib = flake.inputs.nixpkgs.lib;
  home = flake.homeConfigurations.${homeName};
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  disabled = extend {modules.ai.skills.collections.enable = lib.mkForce false;};
  noPi = extend {modules.ai.agents.pi.enable = lib.mkForce false;};
  noCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
  reduced = extend {
    modules.ai.skills.collections.selections = lib.mkForce {pstack = ["why"];};
  };
  optionalSkill = extend {
    roles.ai.tools.skills.collections.selections.pstack = ["why" "benchmark-checklist" "how"];
  };
  noAgents = extend {
    modules.ai.agents = lib.genAttrs ["pi" "kiro" "github-copilot-cli" "claude-code" "codex" "antigravity" "opencode"] (_: {enable = lib.mkForce false;});
  };
  prefix = ".pi/agent/skills/";
  present = c: name: builtins.hasAttr (prefix + name) c.home.file;
  resources = c: c.modules.ai.agents.kiro.settings.resources;
in {
  resolver = import ./resolve.nix {inherit lib;};
  selected = present cfg "diagnosing-bugs" && present cfg "grilling" && present cfg "writing-for-agents";
  moduleDisabled = !(present disabled "diagnosing-bugs") && !(builtins.elem "skill://${cfg.home.homeDirectory}/.kiro/skills/diagnosing-bugs" (resources disabled));
  piDisabled = !(present noPi "diagnosing-bugs");
  codexDisabled = !(builtins.hasAttr ".agents/skills/diagnosing-bugs" noCodex.home.file);
  removedSelection = !(present reduced "diagnosing-bugs") && present reduced "why" && !(present reduced "grilling");
  unrelatedSkillSurvives = present disabled "tmux";
  optionalSelection = present optionalSkill "how" && present optionalSkill "diagnosing-bugs" && present optionalSkill "security-and-hardening";
  routersNotInstalled = !(present cfg "poteto-mode") && !(present cfg "using-agent-skills");
  allAgentsDisabled = !(present noAgents "diagnosing-bugs") && !(builtins.hasAttr "opencode/skills/diagnosing-bugs" noAgents.xdg.configFile);
}
