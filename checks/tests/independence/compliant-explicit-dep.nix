{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.poc.compliant-explicit-dep;
in {
  options.modules.poc.compliant-explicit-dep = {
    enable = lib.mkEnableOption "compliant fixture with explicit interface";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [pkgs.hello];
    # Contributes to an inert registration option on a declared consumer interface.
    modules.poc.consumer.keybindings."poc-hello" = {
      exec = lib.getExe pkgs.hello;
    };
  };
}
