{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource;

  cfg = config.modules.ai.skills.ship-it;

  skillSource = mkSkillSource {
    path = ./.;
    name = "skill-ship-it";
  };
in {
  options.modules.ai.skills.ship-it = {
    enable = mkEnableOption "ship-it skill combining land-it and wrap-up for end-to-end PR delivery";
  };

  config = mkIf cfg.enable {
    modules.ai.registry.skills.ship-it = {
      source = skillSource;
      recursive = true;
    };
  };
}
