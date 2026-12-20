{
  flake,
  system,
  lib,
  ...
}: let
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName};
  extend = settings: (home.extendModules {modules = [settings];}).config;

  allAgentsEnabled = {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode"] (_: {enable = lib.mkForce true;});
  };

  cfg = extend allAgentsEnabled;
  disabled = extend (allAgentsEnabled // {modules.ai.tools.crit.enable = lib.mkForce false;});
  skillsDisabled = extend (allAgentsEnabled // {modules.ai.tools.crit.skills.enable = lib.mkForce false;});

  hasPkg = name: c: lib.any (p: (p.pname or p.name or "") == name) c.home.packages;
  skillNames = ["crit" "crit-cli" "crit-story"];
  homeSkillDirs = [
    ".pi/agent/skills"
    ".claude/skills"
    ".gemini/antigravity-cli/skills"
    ".agents/skills"
  ];
  hasAllSkills = c:
    lib.all (dir: lib.all (skill: c.home.file ? "${dir}/${skill}") skillNames) homeSkillDirs
    && lib.all (skill: c.xdg.configFile ? "opencode/skills/${skill}") skillNames
    && lib.all (skill: !(c.xdg.configFile ? "opencode/skill/${skill}")) skillNames;
  hasNoSkills = c:
    lib.all (dir: lib.all (skill: !(c.home.file ? "${dir}/${skill}")) skillNames) homeSkillDirs
    && lib.all (skill: !(c.xdg.configFile ? "opencode/skills/${skill}")) skillNames
    && lib.all (skill: !(c.xdg.configFile ? "opencode/skill/${skill}")) skillNames;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    roleEnabled = cfg.modules.ai.tools.crit.enable && cfg.modules.ai.tools.crit.skills.enable;
    packageInstalled = hasPkg "crit" cfg;
    skillsInstalledAllAgents = hasAllSkills cfg;
    skillsOptOutKeepsPackage = hasPkg "crit" skillsDisabled && hasNoSkills skillsDisabled;
    moduleDisablesCleanly = !(hasPkg "crit" disabled) && hasNoSkills disabled;
  };
}
