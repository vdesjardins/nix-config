{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) package;

  browserMimeTypes = import ../../../../../../lib/browser-mime-types.nix {inherit lib;};
  cfg = config.modules.desktop.browsers.chromium;
in {
  options.modules.desktop.browsers.chromium = {
    enable = mkEnableOption "chromium browser";

    package = mkOption {
      type = package;
      default = pkgs.chromium;
      description = "Chromium package to install.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      (lib.hm.assertions.assertPlatform "Chromium" pkgs lib.platforms.linux)
    ];

    programs.chromium = {
      enable = true;
      inherit (cfg) package;
    };

    xdg.mimeApps = mkIf pkgs.stdenv.hostPlatform.isLinux {
      associations.added = browserMimeTypes.mkBrowserMimeAssociations "chromium-browser.desktop";
    };
  };
}
