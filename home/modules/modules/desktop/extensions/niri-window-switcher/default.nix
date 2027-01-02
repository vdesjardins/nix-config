{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe mkEnableOption mkIf mkOption mkPackageOption types;

  cfg = config.modules.desktop.extensions.niri-window-switcher;

  listScript = pkgs.writeShellApplication {
    name = "niri-window-switcher-list";
    runtimeInputs = [cfg.niriPackage pkgs.jq];
    text = builtins.readFile ./window-switcher-list.sh;
  };
in {
  options.modules.desktop.extensions.niri-window-switcher = {
    enable = mkEnableOption "the Niri window switcher on Switchblade picker";

    niriPackage = mkPackageOption pkgs "niri" {};

    keybinding = mkOption {
      type = types.nullOr types.str;
      default = "Mod+Alt+W";
      description = ''
        Niri keybinding chord that launches the Switchblade window switcher.
        Defaults to `Mod+Alt+W` so `Mod+W` stays on rofi as rollback until
        owner sign-off; set to `null` to omit the keybinding.
      '';
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    modules.desktop.extensions.switchblade-picker.pickers.niri-windows = {
      title = "Switch Windows";
      placeholder = "Filter windows by title, app, workspace, or output…";
      keywords = ["window" "windows" "switcher" "focus" "niri"];
      listCommand = [(getExe listScript)];
      runCommand = [(getExe cfg.niriPackage) "msg" "action" "focus-window" "--id" "{id}"];
      niriKeybinding =
        if cfg.keybinding == null
        then null
        else {
          key = cfg.keybinding;
          title = "Switch Windows (Switchblade)";
          category = "Navigation";
          keywords = ["window" "switcher" "switchblade" "focus"];
        };
    };
  };
}
