{
  config,
  lib,
  my-packages,
  ...
}:
with lib; let
  cfg = config.modules.ai.skills.tmux;
in {
  options.modules.ai.skills.tmux = {
    enable = mkEnableOption "tmux skill";
    package = mkPackageOption my-packages "skill-tmux" {};
  };

  config = mkIf cfg.enable {
    home.file = {
      ".pi/agent/skills/tmux".source = "${cfg.package}/skills/tmux";
      ".gemini/antigravity-cli/skills/tmux" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/tmux/skills/tmux";
      };
      ".agents/skills/tmux" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/tmux/skills/tmux";
      };
      ".claude/skills/tmux" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/tmux/skills/tmux";
      };
    };

    xdg.configFile = {
      "opencode/skill/tmux".source = "${cfg.package}/skills/tmux";
    };
  };
}
