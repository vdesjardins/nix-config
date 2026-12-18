{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf;

  cfg = config.modules.ai.skills.land-it;
in {
  options.modules.ai.skills.land-it = {
    enable = mkEnableOption "land-it skill";

    package = mkPackageOption my-packages "skill-land-it" {};
  };

  config = mkIf cfg.enable {
    home.file = {
      ".pi/agent/skills/land-it".source = "${cfg.package}/skills/land-it";
      ".gemini/antigravity-cli/skills/land-it" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/land-it";
      };
      ".agents/skills/land-it" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/land-it";
      };
      ".claude/skills/land-it" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/land-it";
      };
    };

    xdg.configFile = {
      "opencode/skill/land-it".source = "${cfg.package}/skills/land-it";
    };
  };
}
