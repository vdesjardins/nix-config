{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.modules.ai.skills.coding-agent-search;

  cassSource = cfg.package.src;
in {
  options.modules.ai.skills.coding-agent-search = {
    enable = mkEnableOption "coding-agent-search skill";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Caller-supplied coding-agent-search package whose source contains SKILL.md.";
    };
  };

  config = mkIf cfg.enable {
    # Install the package
    home.packages = [cfg.package];

    # Link SKILL.md to all agent skill directories
    home.file = {
      ".gemini/antigravity-cli/skills/coding-agent-search/SKILL.md" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cassSource}/SKILL.md";
      };
      ".agents/skills/coding-agent-search/SKILL.md" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cassSource}/SKILL.md";
      };
      ".claude/skills/coding-agent-search/SKILL.md" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cassSource}/SKILL.md";
      };

      ".pi/agent/skills/coding-agent-search/SKILL.md" = {
        source = "${cassSource}/SKILL.md";
      };
    };

    xdg.configFile = {
      "opencode/skill/coding-agent-search/SKILL.md" = {
        source = "${cassSource}/SKILL.md";
      };
    };
  };
}
