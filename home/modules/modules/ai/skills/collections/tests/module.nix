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
  pstackCompanions = extend {
    modules.ai.skills.collections.selections = lib.mkForce {pstack = ["teach" "ketchup-video"];};
  };
  measurement = extend {
    modules.ai.skills.collections.selections = lib.mkForce {pstack = ["principle-explain-the-number"];};
  };
  verification = extend {
    modules.ai.skills.collections.selections = lib.mkForce {pstack = ["create-verification-skill" "create-formal-verification-skill"];};
  };
  noAgents = extend {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode"] (_: {enable = lib.mkForce false;});
  };
  prefix = ".pi/agent/skills/";
  present = c: name: builtins.hasAttr (prefix + name) c.home.file;
in {
  resolver = import ./resolve.nix {inherit lib;};
  selected =
    present cfg "diagnosing-bugs"
    && present cfg "grilling"
    && present cfg "writing-for-agents"
    && present cfg "ketchup-video"
    && present cfg "ketchup"
    && present cfg "teach"
    && present cfg "technical-writing"
    && present cfg "blast-radius"
    && present cfg "tdd"
    && present cfg "correct"
    && present cfg "sharpen"
    && present cfg "reframe"
    && present cfg "in-your-own-words";
  pstackCompanionExpansion =
    present pstackCompanions "teach"
    && present pstackCompanions "bro"
    && present pstackCompanions "ketchup"
    && present pstackCompanions "how"
    && present pstackCompanions "why"
    && present pstackCompanions "unslop"
    && !(present pstackCompanions "tdd");
  principleCompanion = present measurement "benchmark-checklist" && !(present measurement "principle-attack-the-premise");
  verificationSkills = lib.all (present verification) [
    "create-verification-skill"
    "maintain-verification-skill"
    "create-formal-verification-skill"
    "maintain-formal-verification-skill"
    "statechart"
  ];
  verificationDefaults =
    lib.all (present cfg) ["create-verification-skill" "maintain-verification-skill" "maintain-formal-verification-skill"]
    && !(present cfg "create-formal-verification-skill")
    && !(present cfg "statechart");
  typescriptExcluded = !((import ../catalog.nix).pstack ? typescript-best-practices) && !(present cfg "typescript-best-practices");
  moduleDisabled = !(present disabled "diagnosing-bugs");
  piDisabled = !(present noPi "diagnosing-bugs");
  codexDisabled = !(builtins.hasAttr ".agents/skills/diagnosing-bugs" noCodex.home.file);
  removedSelection = !(present reduced "diagnosing-bugs") && present reduced "why" && !(present reduced "grilling");
  unrelatedSkillSurvives = present disabled "flux";
  optionalSelection = present optionalSkill "how" && present optionalSkill "diagnosing-bugs" && present optionalSkill "security-and-hardening";
  routersNotInstalled = !(present cfg "poteto-mode") && !(present cfg "using-agent-skills");
  allAgentsDisabled = !(present noAgents "diagnosing-bugs") && !(builtins.hasAttr "opencode/skills/diagnosing-bugs" noAgents.xdg.configFile);
}
