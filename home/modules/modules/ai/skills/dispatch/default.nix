{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource;

  cfg = config.modules.ai.skills.dispatch;

  skillSource = mkSkillSource {
    path = ./.;
    name = "skill-dispatch";
  };
in {
  options.modules.ai.skills.dispatch = {
    enable = mkEnableOption "dispatch skill for AI assistants";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/dispatch" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = skillSource;
        recursive = true;
      };
      ".agents/skills/dispatch" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = skillSource;
        recursive = true;
      };
      ".claude/skills/dispatch" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = skillSource;
        recursive = true;
      };

      ".pi/agent/skills/dispatch" = {
        source = skillSource;
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/dispatch" = {
        source = skillSource;
        recursive = true;
      };
    };
  };
}
