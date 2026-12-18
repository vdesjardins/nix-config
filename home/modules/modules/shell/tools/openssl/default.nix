{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.shell.tools.openssl;
in {
  options.modules.shell.tools.openssl = {
    enable = mkEnableOption "openssl";
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs; [openssl];

    xdg.configFile = mkIf config.programs.zsh.enable {
      "zsh/functions/tls-server-dump".source = ./zsh/functions/tls-server-dump;
      "zsh/functions/tls-decode-bundle".source = ./zsh/functions/tls-decode-bundle;
    };
  };
}
