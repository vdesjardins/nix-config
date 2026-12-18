{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.shell.tools.vault;
in {
  options.modules.shell.tools.vault = {
    enable = mkEnableOption "vault";
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs; [vault];

    xdg.configFile = mkIf config.programs.zsh.enable {
      "zsh/functions/vault-copy".source = ./zsh/functions/vault-copy;
    };

    programs.zsh.initContent = ''
      source ${pkgs.vault}/share/bash-completion/completions/vault.bash
    '';
  };
}
