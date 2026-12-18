{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  cfg = config.modules.ai.skills.skill-creator;
in {
  options.modules.ai.skills.skill-creator = {
    enable = mkEnableOption "skill-creator";
    package = mkOption {
      type = lib.types.package;
      default = my-packages.skill-creator;
      description = "skill-creator package";
    };
  };

  config = mkIf cfg.enable {
    home.file = {
      ".pi/agent/skills/skill-creator".source = "${cfg.package}/skills/skill-creator";
      ".gemini/antigravity-cli/skills/skill-creator" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/skill-creator";
      };
      ".agents/skills/skill-creator" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/skill-creator";
      };
      ".claude/skills/skill-creator" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/skill-creator";
      };
    };

    xdg.configFile = {
      "opencode/skill/skill-creator".source = "${cfg.package}/skills/skill-creator";
    };
  };
}
