{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource patchSkillScripts;

  cfg = config.modules.ai.skills.dispatch;

  skillSource = patchSkillScripts {
    inherit pkgs;
    name = "skill-dispatch";
    source = mkSkillSource {
      path = ./.;
      name = "skill-dispatch-src";
    };
  };
in {
  options.modules.ai.skills.dispatch = {
    enable = mkEnableOption "dispatch skill for AI assistants";
  };

  config = mkIf cfg.enable {
    modules.ai.registry.skills.dispatch = {
      source = skillSource;
      recursive = true;
    };
  };
}
