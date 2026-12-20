{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource;

  cfg = config.modules.ai.skills.conventional-commits;

  skillSource = mkSkillSource {
    path = ./.;
    name = "skill-conventional-commits";
  };
in {
  options.modules.ai.skills.conventional-commits = {
    enable = mkEnableOption "conventional-commits skill for AI assistants";
  };

  config = mkIf cfg.enable {
    modules.ai.registry.skills.conventional-commits = {
      source = skillSource;
      recursive = true;
    };
  };
}
