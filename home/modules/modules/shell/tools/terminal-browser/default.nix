{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.terminal-browser;
in {
  options.modules.shell.tools.terminal-browser = {
    enable = lib.mkEnableOption "Terminal Browser, a Chromium browser drawn in the terminal";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Terminal Browser package from the pinned llm-agents input, adapted for store installs.";
      default = pkgs.callPackage ./package.nix {
        inherit (inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}) terminal-browser;
      };
      defaultText = lib.literalMD "patched `llm-agents` `terminal-browser`";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package];
    modules.shell.tools.leaf.browserPackage = lib.mkDefault cfg.package;
  };
}
