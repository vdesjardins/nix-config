{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf;

  cfg = config.modules.ai.skills.land-it;
in {
  options.modules.ai.skills.land-it = {
    enable = mkEnableOption "land-it skill";

    package = mkPackageOption my-packages "skill-land-it" {};
  };

  config = mkIf cfg.enable {
    modules.ai.registry.skills.land-it.source = "${cfg.package}/skills/land-it";
  };
}
