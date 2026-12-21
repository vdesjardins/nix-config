{
  flake,
  system,
  lib,
  pkgs,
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

  withOpener = extend {modules.ai.tools.crit.openCommand = lib.mkForce "/opt/open-url";};
  withoutOpener = extend {modules.ai.tools.crit.openCommand = lib.mkForce null;};
  activation = c: c.home.activation.critOpenCommand.data;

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
    openerConfigured = lib.hasInfix "-crit-open-cmd" (activation withOpener);
    noOpenerClearsManagedValue = !(lib.hasInfix "-crit-open-cmd" (activation withoutOpener));
    disableRemovesActivation = !(disabled.home.activation ? critOpenCommand);
  };

  checks.open-cmd = let
    setOpenCmd = pkgs.writeShellApplication {
      name = "crit-set-open-cmd";
      runtimeInputs = [pkgs.coreutils pkgs.jq];
      text = builtins.readFile ../set-open-cmd.sh;
    };
  in
    pkgs.runCommand "crit-open-cmd-check" {nativeBuildInputs = [setOpenCmd pkgs.jq];} ''
      managed=/nix/store/aaaa-crit-open-cmd
      apply() { crit-set-open-cmd "$1" "$PWD/$2/.config/crit/config.json" "$PWD/$2/.crit.config.json"; }

      apply "" fresh
      test ! -e fresh
      apply $managed fresh
      test "$(jq -r .open_cmd fresh/.config/crit/config.json)" = $managed
      test "$(stat -c %a fresh/.config/crit/config.json)" = 600

      mkdir -p legacy/.crit
      echo '{"auth_token":"t"}' > legacy/.crit.config.json
      apply $managed legacy
      test ! -e legacy/.config
      test "$(jq -r '.auth_token + " " + .open_cmd' legacy/.crit.config.json)" = "t $managed"
      apply /nix/store/bbbb-crit-open-cmd legacy
      test "$(jq -r .open_cmd legacy/.crit.config.json)" = /nix/store/bbbb-crit-open-cmd
      apply "" legacy
      test "$(jq -c . legacy/.crit.config.json)" = '{"auth_token":"t"}'

      echo '{"open_cmd":"/usr/bin/mine"}' > legacy/.crit.config.json
      apply $managed legacy
      apply "" legacy
      test "$(jq -r .open_cmd legacy/.crit.config.json)" = /usr/bin/mine

      echo 'not json' > legacy/.crit.config.json
      apply $managed legacy
      test "$(cat legacy/.crit.config.json)" = 'not json'
      touch "$out"
    '';
}
