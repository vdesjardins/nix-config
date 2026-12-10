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
    modules.ai.agents = {
      kiro.settings.resources = [
        "skill://${config.home.homeDirectory}/.kiro/skills/land-it"
      ];

      github-copilot-cli.settings.resources = [
        "skill://${config.home.homeDirectory}/.copilot/skills/land-it"
      ];
    };

    home.file = {
      ".kiro/skills/land-it".source = "${cfg.package}/skills/land-it";
      ".copilot/skills/land-it".source = "${cfg.package}/skills/land-it";
      ".pi/agent/skills/land-it".source = "${cfg.package}/skills/land-it";
      ".gemini/antigravity-cli/skills/land-it" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = "${cfg.package}/skills/land-it";
      };
      ".agents/skills/land-it" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = "${cfg.package}/skills/land-it";
      };
      ".claude/skills/land-it" = lib.mkIf config.modules.ai.agents.claude-code.enable {
        source = "${cfg.package}/skills/land-it";
      };
    };

    xdg.configFile = {
      "opencode/skill/land-it".source = "${cfg.package}/skills/land-it";
      ".copilot/skills/land-it".source = "${cfg.package}/skills/land-it";
    };
  };
}
