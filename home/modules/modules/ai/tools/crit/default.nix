{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.crit;

  skills = [
    "crit"
    "crit-cli"
    "crit-story"
  ];

  skillsPackage = pkgs.runCommand "crit-skills-${cfg.package.version or "0"}" {} ''
    mkdir -p "$out/skills"
    src="${cfg.package.src}"
    if [ -d "$src/integrations/claude-code/skills" ]; then
      skills_root="$src/integrations/claude-code/skills"
    else
      tmpdir="$(mktemp -d)"
      tar -xf "$src" -C "$tmpdir"
      skills_root="$(find "$tmpdir" -maxdepth 4 -type d -path '*/integrations/claude-code/skills' | head -n 1)"
    fi
    for skill in ${lib.concatStringsSep " " skills}; do
      cp -r "$skills_root/$skill" "$out/skills/$skill"
    done
  '';

  mkSkillFiles = baseDir:
    builtins.listToAttrs (
      map (
        skill: {
          name = "${baseDir}/${skill}";
          value.source = "${skillsPackage}/skills/${skill}";
        }
      )
      skills
    );
in {
  options.modules.ai.tools.crit = {
    enable = mkEnableOption "crit - local-first review tool for coding-agent plans, diffs, and web pages";

    package = mkOption {
      type = types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.crit;
      description = "The crit package from the pinned llm-agents input.";
    };

    skills.enable = mkEnableOption "crit agent skills (crit, crit-cli, crit-story) for all enabled coding agents";
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    home.file = lib.mkIf cfg.skills.enable (
      mkSkillFiles ".pi/agent/skills"
      // lib.optionalAttrs config.modules.ai.agents.claude-code.enable (mkSkillFiles ".claude/skills")
      // lib.optionalAttrs config.modules.ai.agents.antigravity.enable (mkSkillFiles ".gemini/antigravity-cli/skills")
      // lib.optionalAttrs config.modules.ai.agents.codex.enable (mkSkillFiles ".agents/skills")
    );

    xdg.configFile = lib.mkIf cfg.skills.enable (mkSkillFiles "opencode/skill");
  };
}
