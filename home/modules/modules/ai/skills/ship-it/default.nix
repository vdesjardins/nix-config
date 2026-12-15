{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.skills.ship-it;

  skillSource = builtins.path {
    path = ./.;
    name = "skill-ship-it";
    filter = path: _type: let
      rel = lib.removePrefix (toString ./. + "/") (toString path);
    in
      rel != "default.nix" && rel != "tests" && !(lib.hasPrefix "tests/" rel);
  };
in {
  options.modules.ai.skills.ship-it = {
    enable = mkEnableOption "ship-it skill combining land-it and wrap-up for end-to-end PR delivery";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/ship-it" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = skillSource;
        recursive = true;
      };

      ".agents/skills/ship-it" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = skillSource;
        recursive = true;
      };

      ".claude/skills/ship-it" = lib.mkIf config.modules.ai.agents.claude-code.enable {
        source = skillSource;
        recursive = true;
      };

      ".pi/agent/skills/ship-it" = {
        source = skillSource;
        recursive = true;
      };
    };

    xdg.configFile = {
      "opencode/skill/ship-it" = {
        source = skillSource;
        recursive = true;
      };
    };
  };
}
