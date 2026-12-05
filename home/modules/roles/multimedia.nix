{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.roles.multimedia;
in {
  options.roles.multimedia = {
    enable = mkEnableOption "desktop.multimedia";
  };

  config = mkIf cfg.enable {
    modules.shell.tools.spotifyd = {
      enable = true;
      # Linux hosts in this repository use systemd-networkd.
      waitForNetwork = pkgs.stdenv.hostPlatform.isLinux;
    };
    programs.ncspot.enable = true;
  };
}
