{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource;

  cfg = config.modules.ai.skills.conventional-commits;

  skillSource = mkSkillSource {
    path = ./.;
    name = "skill-conventional-commits";
  };
in {
  options.modules.ai.skills.conventional-commits = {
    enable = mkEnableOption "conventional-commits skill for AI assistants";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/conventional-commits" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = skillSource;
        recursive = true;
      };
      ".agents/skills/conventional-commits" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = skillSource;
        recursive = true;
      };
      ".claude/skills/conventional-commits" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = skillSource;
        recursive = true;
      };

      ".pi/agent/skills/conventional-commits" = {
        source = skillSource;
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/conventional-commits" = {
        source = skillSource;
        recursive = true;
      };
    };
  };
}
