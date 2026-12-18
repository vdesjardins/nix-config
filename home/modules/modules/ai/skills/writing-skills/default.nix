{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  cfg = config.modules.ai.skills.writing-skills;
in {
  options.modules.ai.skills.writing-skills = {
    enable = mkEnableOption "writing-skills";
    package = mkOption {
      type = lib.types.package;
      default = my-packages.writing-skills;
      description = "writing-skills package";
    };
  };

  config = mkIf cfg.enable {
    home.file = {
      ".pi/agent/skills/writing-skills".source = "${cfg.package}/skills/writing-skills";
      ".gemini/antigravity-cli/skills/writing-skills" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/writing-skills";
      };
      ".agents/skills/writing-skills" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/writing-skills";
      };
      ".claude/skills/writing-skills" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/writing-skills";
      };
    };

    xdg.configFile = {
      "opencode/skill/writing-skills".source = "${cfg.package}/skills/writing-skills";
    };
  };
}
