{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.desktop.terminal.rex-rune;
in {
  options.modules.desktop.terminal.rex-rune = {
    enable = lib.mkEnableOption "Rex Rune native GUI client for Rex servers";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.rex-rune or null;
      defaultText = lib.literalExpression "inputs.rex-rune.packages.\${pkgs.stdenv.hostPlatform.system}.rex-rune or null";
      description = "Rex Rune package from the pinned upstream flake (Linux only).";
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = lib.optionals (cfg.package != null) [cfg.package];
  };
}
