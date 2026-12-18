{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption;
  inherit (lib.types) package;

  cfg = config.modules.ai.plugins.hunk;
in {
  options.modules.ai.plugins.hunk = {
    enable = mkEnableOption "hunk terminal diff viewer with AI review skill";
    package = mkOption {
      type = package;
      default = inputs.hunk.packages.${pkgs.stdenv.hostPlatform.system}.hunk;
      description = "The hunk package to use.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    programs.opencode.settings.permission.bash = {
      "hunk *" = "allow";
    };

    home.file = {
      ".pi/agent/skills/hunk-review".source = "${cfg.package}/skills/hunk-review";
      ".gemini/antigravity-cli/skills/hunk-review" = lib.mkIf (config.modules.ai.agents.antigravity.enable or false) {
        source = "${cfg.package}/skills/hunk-review";
      };
      ".agents/skills/hunk-review" = lib.mkIf (config.modules.ai.agents.codex.enable or false) {
        source = "${cfg.package}/skills/hunk-review";
      };
      ".claude/skills/hunk-review" = lib.mkIf (config.modules.ai.agents.claude-code.enable or false) {
        source = "${cfg.package}/skills/hunk-review";
      };
    };

    xdg.configFile = {
      "opencode/skill/hunk-review".source = "${cfg.package}/skills/hunk-review";
    };
  };
}
