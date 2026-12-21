{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.terminal-browser;
  format = pkgs.formats.json {};
  openUrl = pkgs.writeShellApplication {
    name = "terminal-browser-open-url";
    runtimeEnv.TERMINAL_BROWSER = lib.getExe cfg.package;
    text = builtins.readFile ./open-url.sh;
  };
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
    shortcuts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      example = {"page.reload" = ["ctrl+r" "f5"];};
      description = ''
        Key chords per Terminal Browser command, written to `shortcuts.json`.
        A list replaces the command's upstream chords; an empty list unbinds it.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package];
    modules = {
      ai.tools.crit.openCommand = lib.mkDefault (lib.getExe openUrl);
      shell.tools.leaf.browserPackage = lib.mkDefault cfg.package;

      # Terminal multiplexers commonly bind ctrl+l, ctrl+k and alt+k, so add a
      # second chord and keep upstream's for terminals that pass them through.
      shell.tools.terminal-browser.shortcuts = {
        "url.edit" = lib.mkDefault ["ctrl+l" "alt+d"];
        palette = lib.mkDefault ["ctrl+k" "alt+k" "alt+p"];
      };
    };
    xdg.configFile."terminal-browser/shortcuts.json".source =
      format.generate "terminal-browser-shortcuts.json" cfg.shortcuts;
  };
}
