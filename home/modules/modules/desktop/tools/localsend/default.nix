{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption optionals types;

  cfg = config.modules.desktop.tools.localsend;
in {
  options.modules.desktop.tools.localsend = {
    enable = mkEnableOption "LocalSend for LAN file sharing";

    package = mkOption {
      type = types.package;
      default = pkgs.localsend;
      description = "LocalSend package to install.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = optionals pkgs.stdenv.hostPlatform.isLinux [
      cfg.package
    ];
  };
}
