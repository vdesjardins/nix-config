{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.graphify;

  # skill.md is installed by setuptools into the package's site-packages
  skillMd = "${my-packages.graphify}/${my-packages.graphify.pythonModule.sitePackages}/graphify/skill.md";
in {
  options.modules.ai.tools.graphify = {
    enable = mkEnableOption "graphify - Claude Code skill to turn code/docs into queryable knowledge graph";
  };

  config = mkIf cfg.enable {
    home = {
      # Install the graphify CLI (buildPythonPackage wraps entry points under bin/)
      packages = [my-packages.graphify];

      # Place skill.md for each agent that reads from a skills directory
      file = {
        ".pi/agent/skills/graphify/SKILL.md".source = skillMd;
        ".gemini/antigravity-cli/skills/graphify/SKILL.md" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
          source = skillMd;
        };
        ".agents/skills/graphify/SKILL.md" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
          source = skillMd;
        };
        ".claude/skills/graphify/SKILL.md" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
          source = skillMd;
        };
      };
    };

    # OpenCode reads skills from ~/.config/opencode/skill/
    xdg.configFile."opencode/skill/graphify/SKILL.md".source = skillMd;
  };
}
