{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;

  cfg = config.modules.shell.tools.gputaskman;
in {
  options.modules.shell.tools.gputaskman = {
    enable = mkEnableOption "gputaskman, a terminal GPU process monitor (`gtm`)";

    package = mkOption {
      type = lib.types.package;
      default = inputs.gputaskman.packages.${pkgs.stdenv.hostPlatform.system}.gputaskman.overrideAttrs {
        # Replaces upstream's postPatch: its uv_build bound rejects our nixpkgs,
        # and card names are only looked up in FHS locations.
        postPatch = ''
          sed -i 's/"uv_build>=[^"]*"/"uv_build"/' pyproject.toml
          substituteInPlace src/gputaskman/drm.py \
            --replace-fail /usr/share/hwdata/pci.ids ${pkgs.hwdata}/share/hwdata/pci.ids
        '';
      };
      defaultText = lib.literalExpression "the gputaskman flake input, patched for NixOS";
      description = "gputaskman package to install.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [cfg.package];
  };
}
