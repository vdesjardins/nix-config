{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkDefault mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.roles.desktop.browsers;
in {
  options.roles.desktop.browsers = {
    enable = mkEnableOption "desktop.browsers";
    chromium.enable = mkOption {
      type = types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = "Enable Chromium browser";
    };
  };

  config = mkIf cfg.enable {
    modules.desktop = {
      browsers = {
        chromium.enable = mkDefault cfg.chromium.enable;
        firefox = {
          enable = true;
          enablePolicies = true;
        };
        tridactyl.enable = true;
        bitwarden.enable = true;
      };
    };
  };
}
