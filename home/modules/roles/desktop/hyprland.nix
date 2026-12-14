{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.roles.desktop.hyprland;

  wallpapersPath = "${config.home.homeDirectory}/Pictures/Wallpapers/";
in {
  options.roles.desktop.hyprland = {
    enable = mkEnableOption "desktop.hyprland";
  };

  config = mkIf cfg.enable {
    modules.desktop = {
      window-managers.hyprland = {
        enable = true;
        inherit wallpapersPath;
      };
      tools = {
        fcitx5.enable = true;
        ocr.enable = lib.mkDefault true;
        satty.enable = lib.mkDefault true;
        screen-recorder.enable = lib.mkDefault true;
      };
    };
  };
}
