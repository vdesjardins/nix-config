{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.skills.chief-of-staff;
in {
  options.modules.ai.skills.chief-of-staff = {
    enable = mkEnableOption "chief-of-staff skill for AI assistants";
  };

  config = mkIf cfg.enable {
    modules.ai.agents = {
      kiro.settings.resources = [
        "skill://${config.home.homeDirectory}/.kiro/skills/chief-of-staff"
      ];

      github-copilot-cli.settings.resources = [
        "skill://${config.home.homeDirectory}/.copilot/skills/chief-of-staff"
      ];
    };

    home.file = {
      ".kiro/skills/chief-of-staff" = {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };

      ".copilot/skills/chief-of-staff" = {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };

      ".gemini/antigravity-cli/skills/chief-of-staff" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };
      ".agents/skills/chief-of-staff" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };
      ".claude/skills/chief-of-staff" = lib.mkIf config.modules.ai.agents.claude-code.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };

      ".pi/agent/skills/chief-of-staff" = {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/chief-of-staff" = {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };

      ".copilot/skills/chief-of-staff" = {
        source = builtins.path {
          path = ./.;
          name = "skill-chief-of-staff";
        };
        recursive = true;
      };
    };
  };
}
