{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.open-code-review;

  skills = [
    "open-code-review"
    "open-code-review-delegate"
  ];

  mkSkillFiles = baseDir:
    builtins.listToAttrs (
      map (
        skill: {
          name = "${baseDir}/${skill}";
          value.source = "${cfg.package}/share/open-code-review/skills/${skill}";
        }
      )
      skills
    );
in {
  options.modules.ai.tools.open-code-review = {
    enable = mkEnableOption "Open Code Review CLI and agent skills";

    package = mkOption {
      type = types.package;
      default = my-packages.open-code-review;
      description = "The open-code-review package to use";
    };

    skills.enable = mkEnableOption "Open Code Review agent skills (open-code-review, open-code-review-delegate)";
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    home.file =
      lib.optionalAttrs cfg.skills.enable (
        mkSkillFiles ".pi/agent/skills"
        // mkSkillFiles ".kiro/skills"
        // mkSkillFiles ".copilot/skills"
        // lib.optionalAttrs config.modules.ai.agents.claude-code.enable (mkSkillFiles ".claude/skills")
        // lib.optionalAttrs config.modules.ai.agents.antigravity.enable (mkSkillFiles ".gemini/antigravity-cli/skills")
        // lib.optionalAttrs config.modules.ai.agents.codex.enable (mkSkillFiles ".agents/skills")
      )
      // lib.optionalAttrs config.modules.ai.agents.claude-code.enable {
        ".claude/commands/ocr-review.md".source = "${cfg.package}/share/open-code-review/claude-commands/review.md";
        ".claude/commands/ocr-delegate-review.md".source = "${cfg.package}/share/open-code-review/claude-commands/delegate-review.md";
      };

    xdg.configFile =
      lib.optionalAttrs cfg.skills.enable (mkSkillFiles "opencode/skill")
      // lib.optionalAttrs config.modules.ai.agents.opencode.enable {
        "opencode/plugins/open-code-review.ts".source = "${cfg.package}/share/open-code-review/opencode/open-code-review.ts";
      };
  };
}
