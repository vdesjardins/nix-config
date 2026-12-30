{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) enum str;

  cfg = config.modules.desktop.extensions.dconf;
in {
  options.modules.desktop.extensions.dconf = {
    enable = mkEnableOption "dconf";

    font = mkOption {
      type = str;
    };

    fileChooserLocationMode = mkOption {
      type = enum ["path-bar" "filename-entry"];
      default = "filename-entry";
      description = "Default GTK file chooser location mode.";
    };
  };

  config = mkIf cfg.enable {
    dconf = {
      inherit (cfg) enable;

      settings."org/gtk/settings/file-chooser" = {
        location-mode = cfg.fileChooserLocationMode;
      };
    };
  };
}
