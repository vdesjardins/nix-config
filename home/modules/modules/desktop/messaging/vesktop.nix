{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.desktop.messaging.vesktop;
in {
  options.modules.desktop.messaging.vesktop = {
    enable = mkEnableOption "Vesktop Discord client";
  };

  config = mkIf cfg.enable {
    programs.vesktop.enable = true;
  };
}
