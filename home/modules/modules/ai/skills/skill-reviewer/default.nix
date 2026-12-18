{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  cfg = config.modules.ai.skills.skill-reviewer;
in {
  options.modules.ai.skills.skill-reviewer = {
    enable = mkEnableOption "skill-reviewer";
    package = mkOption {
      type = lib.types.package;
      default = my-packages.skill-reviewer;
      description = "skill-reviewer package";
    };
  };

  config = mkIf cfg.enable {
    home.file = {
      ".pi/agent/skills/skill-reviewer".source = "${cfg.package}/skills/skill-reviewer/skills/skill-reviewer";
      ".gemini/antigravity-cli/skills/skill-reviewer" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/skill-reviewer/skills/skill-reviewer";
      };
      ".agents/skills/skill-reviewer" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/skill-reviewer/skills/skill-reviewer";
      };
      ".claude/skills/skill-reviewer" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/skill-reviewer/skills/skill-reviewer";
      };
    };

    xdg.configFile = {
      "opencode/skill/skill-reviewer".source = "${cfg.package}/skills/skill-reviewer/skills/skill-reviewer";
    };
  };
}
