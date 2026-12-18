{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) str;

  cfg = config.modules.shell.tools.btop;
in {
  options.modules.shell.tools.btop = {
    enable = mkEnableOption "btop";

    color-scheme = mkOption {
      type = lib.types.nullOr str;
      default = null;
      description = "Theme override; null keeps btop's own default.";
    };
  };

  config = mkIf cfg.enable {
    programs.btop = {
      enable = true;
      settings = {
        color_theme = mkIf (cfg.color-scheme != null) cfg.color-scheme;
        vim_keys = true;
      };
    };
  };
}
