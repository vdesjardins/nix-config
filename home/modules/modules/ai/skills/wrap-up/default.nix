{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.skills.wrap-up;

  skillSource = builtins.path {
    path = ./.;
    name = "skill-wrap-up";
  };
in {
  options.modules.ai.skills.wrap-up = {
    enable = mkEnableOption "wrap-up skill for merging PRs, cleaning up worktrees/branches, and updating tickets";
  };

  config = mkIf cfg.enable {
    modules.ai.agents = {
      kiro.settings.resources = [
        "skill://${config.home.homeDirectory}/.kiro/skills/wrap-up"
      ];

      github-copilot-cli.settings.resources = [
        "skill://${config.home.homeDirectory}/.copilot/skills/wrap-up"
      ];
    };

    home.file = {
      ".kiro/skills/wrap-up" = {
        source = skillSource;
        recursive = true;
      };

      ".copilot/skills/wrap-up" = {
        source = skillSource;
        recursive = true;
      };

      ".gemini/antigravity-cli/skills/wrap-up" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = skillSource;
        recursive = true;
      };

      ".agents/skills/wrap-up" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = skillSource;
        recursive = true;
      };

      ".claude/skills/wrap-up" = lib.mkIf config.modules.ai.agents.claude-code.enable {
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

      ".copilot/skills/wrap-up" = {
        source = skillSource;
        recursive = true;
      };
    };
  };
}
