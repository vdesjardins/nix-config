{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.skills.dispatch;

  skillSource = builtins.path {
    path = ./.;
    name = "skill-dispatch";
    filter = path: _type: let
      rel = lib.removePrefix (toString ./. + "/") (toString path);
    in
      rel != "default.nix" && rel != "tests" && !(lib.hasPrefix "tests/" rel);
  };
in {
  options.modules.ai.skills.dispatch = {
    enable = mkEnableOption "dispatch skill for AI assistants";
  };

  config = mkIf cfg.enable {
    home.file = {
      ".gemini/antigravity-cli/skills/dispatch" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = skillSource;
        recursive = true;
      };
      ".agents/skills/dispatch" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = skillSource;
        recursive = true;
      };
      ".claude/skills/dispatch" = lib.mkIf config.modules.ai.agents.claude-code.enable {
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
