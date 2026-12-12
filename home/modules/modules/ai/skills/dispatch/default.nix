{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.skills.dispatch;
in {
  options.modules.ai.skills.dispatch = {
    enable = mkEnableOption "dispatch skill for AI assistants";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/dispatch" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-dispatch";
        };
        recursive = true;
      };
      ".agents/skills/dispatch" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-dispatch";
        };
        recursive = true;
      };
      ".claude/skills/dispatch" = lib.mkIf config.modules.ai.agents.claude-code.enable {
        source = builtins.path {
          path = ./.;
          name = "skill-dispatch";
        };
        recursive = true;
      };

      ".pi/agent/skills/dispatch" = {
        source = builtins.path {
          path = ./.;
          name = "skill-dispatch";
        };
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/dispatch" = {
        source = builtins.path {
          path = ./.;
          name = "skill-dispatch";
        };
        recursive = true;
      };
    };
  };
}
