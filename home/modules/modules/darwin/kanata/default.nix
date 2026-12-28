{
  pkgs,
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;

  cfg = config.modules.darwin.kanata;
in {
  options.modules.darwin.kanata.enable = lib.mkEnableOption "Kanata and the Miryoku config for manual use";

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
    home.packages = [pkgs.kanata];

    xdg.configFile."kanata/kanata.kbd".source = ./kanata.kbd;
  };
}
