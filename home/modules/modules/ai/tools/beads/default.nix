{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption optionalAttrs types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.beads;
  skillMd = ./SKILL.md;
in {
  options.modules.ai.tools.beads = {
    enable = mkEnableOption "Beads - Dolt-backed graph issue tracker and memory system for AI coding agents";

    dolt = {
      host = mkOption {
        type = types.nullOr types.str;
        default = "falcon.cerberus-pollux.ts.net";
        description = "Default remote Dolt SQL server hostname for Beads (null to omit environment default).";
      };

      port = mkOption {
        type = types.port;
        default = 3307;
        description = "Default remote Dolt SQL server port for Beads.";
      };
    };
  };

  config = mkIf cfg.enable {
    home = {
      packages = [
        pkgs.beads
        pkgs.dolt
      ];

      sessionVariables = optionalAttrs (cfg.dolt.host != null) {
        BEADS_DOLT_SERVER_HOST = cfg.dolt.host;
        BEADS_DOLT_SERVER_PORT = toString cfg.dolt.port;
      };

      file = {
        ".pi/agent/skills/beads/SKILL.md".source = skillMd;
        ".gemini/antigravity-cli/skills/beads/SKILL.md" = mkIf (config.modules.ai.agents.antigravity.enable or false) {
          source = skillMd;
        };
        ".agents/skills/beads/SKILL.md" = mkIf (config.modules.ai.agents.codex.enable or false) {
          source = skillMd;
        };
        ".claude/skills/beads/SKILL.md" = mkIf (config.modules.ai.agents.claude-code.enable or false) {
          source = skillMd;
        };
      };
    };

    xdg.configFile."opencode/skill/beads/SKILL.md".source = skillMd;
  };
}
