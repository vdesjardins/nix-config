{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.poc.bad-missing-enable-guard;
in {
  options.modules.poc.bad-missing-enable-guard = {
    enable = lib.mkEnableOption "violating fixture: missing enable guard";
  };

  # VIOLATION: home.packages is set unconditionally outside lib.mkIf cfg.enable.
  config = {
    home.packages = [pkgs.hello];
    xdg.configFile = lib.mkIf cfg.enable {
      "poc-missing-guard/config".text = "ok";
    };
  };
}
