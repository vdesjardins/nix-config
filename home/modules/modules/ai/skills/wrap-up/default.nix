{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource patchSkillScripts;

  cfg = config.modules.ai.skills.wrap-up;

  skillSource = patchSkillScripts {
    inherit pkgs;
    name = "skill-wrap-up";
    source = mkSkillSource {
      path = ./.;
      name = "skill-wrap-up-src";
    };
  };
in {
  options.modules.ai.skills.wrap-up = {
    enable = mkEnableOption "wrap-up skill for merging PRs, cleaning up worktrees/branches, and updating tickets";
  };

  config = mkIf cfg.enable {
    modules.ai.registry.skills.wrap-up = {
      source = skillSource;
      recursive = true;
    };
  };
}
