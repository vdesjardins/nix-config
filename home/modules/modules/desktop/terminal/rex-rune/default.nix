{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.desktop.terminal.rex-rune;
  appearance = {
    font_family = cfg.font;
    font_fallbacks = cfg.fontFallbacks;
    terminal_theme =
      if cfg.theme == null
      then null
      else "named:${cfg.theme}";
  };
in {
  options.modules.desktop.terminal.rex-rune = {
    enable = lib.mkEnableOption "Rex Rune native GUI client for Rex servers";

    focusFollowsMouse = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Focus the pane under the pointer in Rex Rune. Home Manager merges this
        into Rune's workspace settings, removing the key when disabled.
        Restart Rune after activation to load the new value.
      '';
    };

    font = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Terminal font family. Null removes the override.";
    };

    fontFallbacks = lib.mkOption {
      type = lib.types.nullOr (lib.types.listOf lib.types.str);
      default = null;
      description = "Ordered terminal fallback font families. Null removes the override.";
    };

    theme = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[^./][^/]*");
      default = null;
      description = "Ghostty palette filename for the terminal. Null removes the override.";
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.rex-rune or null;
      defaultText = lib.literalExpression "inputs.rex-rune.packages.\${pkgs.stdenv.hostPlatform.system}.rex-rune or null";
      description = "Rex Rune package from the pinned upstream flake (Linux only).";
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = lib.optionals (cfg.package != null) [cfg.package];

    xdg.configFile = lib.mkIf (cfg.theme != null) {
      "ghostty/themes/${cfg.theme}".source = "${pkgs.ghostty}/share/ghostty/themes/${cfg.theme}";
    };

    home.activation.rexRuneWorkspace = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${lib.getExe pkgs.python3} ${./merge-workspace.py} \
        ${lib.escapeShellArg "${config.xdg.configHome}/rex-rune/workspace.json"} \
        ${lib.boolToString cfg.focusFollowsMouse} ${lib.escapeShellArg (builtins.toJSON appearance)}
    '';
  };
}
