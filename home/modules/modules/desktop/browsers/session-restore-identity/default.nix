{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.desktop.browsers.session-restore-identity;
  extension = my-packages.desktop-session-restore-firefox-extension;
in {
  options.modules.desktop.browsers.session-restore-identity = {
    enable = mkEnableOption "durable Firefox window identity for desktop-session-restore";
  };

  config = mkIf cfg.enable {
    modules.desktop.browsers.firefox.extensions = [
      {
        package = extension;
        nativeMessagingHost = my-packages.desktop-session-restore;
      }
    ];

    warnings = lib.optional (!extension.isSigned) ''
      desktop-session-restore-firefox-extension ${extension.version} is unsigned:
      release Firefox will not load it. See the package README.
    '';
  };
}
