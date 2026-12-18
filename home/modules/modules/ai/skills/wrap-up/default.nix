{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource;

  cfg = config.modules.ai.skills.wrap-up;

  skillSource = mkSkillSource {
    path = ./.;
    name = "skill-wrap-up";
  };
in {
  options.modules.ai.skills.wrap-up = {
    enable = mkEnableOption "wrap-up skill for merging PRs, cleaning up worktrees/branches, and updating tickets";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/wrap-up" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = skillSource;
        recursive = true;
      };

      ".agents/skills/wrap-up" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = skillSource;
        recursive = true;
      };

      ".claude/skills/wrap-up" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = skillSource;
        recursive = true;
      };

      ".pi/agent/skills/wrap-up" = {
        source = skillSource;
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/wrap-up" = {
        source = skillSource;
        recursive = true;
      };
    };
  };
}
