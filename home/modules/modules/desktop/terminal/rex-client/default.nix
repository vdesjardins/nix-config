{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  cfg = config.modules.desktop.terminal.rex-client;
in {
  options.modules.desktop.terminal.rex-client = {
    enable = lib.mkEnableOption "the official Rex.app client on macOS";

    package = lib.mkOption {
      type = lib.types.package;
      default = my-packages.rex-app;
      defaultText = lib.literalExpression "my-packages.rex-app";
      description = "Rex.app package. Its built-in updater cannot write to the Nix store.";
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
    home.packages = [cfg.package];
  };
}
