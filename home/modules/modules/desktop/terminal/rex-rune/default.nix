{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.desktop.terminal.rex-rune;
  json = pkgs.formats.json {};
  # Each shorthand option is sugar over `settings`; an unset one is listed in
  # `unset` so that dropping it removes the key from workspace.json.
  sugar = [
    {
      path = ["interface" "focus_follows_mouse"];
      value =
        if cfg.focusFollowsMouse
        then true
        else null;
    }
    {
      path = ["font_family"];
      value = cfg.font;
    }
    {
      path = ["font_fallbacks"];
      value = cfg.fontFallbacks;
    }
    {
      path = ["terminal_theme"];
      value =
        if cfg.theme == null
        then null
        else "named:${cfg.theme}";
    }
  ];
  set = lib.foldl' lib.recursiveUpdate {} (
    (map (entry: lib.setAttrByPath entry.path entry.value) (builtins.filter (entry: entry.value != null) sugar))
    ++ [cfg.settings]
  );
  request = {
    inherit set;
    unset = map (entry: entry.path) (builtins.filter (entry: entry.value == null) sugar);
  };
in {
  options.modules.desktop.terminal.rex-rune = {
    enable = lib.mkEnableOption "Rex Rune native GUI client for Rex servers";

    focusFollowsMouse = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Focus the pane under the pointer in Rex Rune. Shorthand for
        `settings.interface.focus_follows_mouse`; Home Manager removes the key
        when disabled. Restart Rune after activation to load the new value.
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

    settings = lib.mkOption {
      inherit (json) type;
      default = {};
      example = {
        match_system_appearance = true;
        terminal.copy_on_selection = true;
      };
      description = ''
        Keys deep-merged into Rune's `workspace.json` on activation. Nested
        sets merge key by key; other keys, such as the saved host list, are
        left alone. Rune keeps window state (sessions, sidebar, window size)
        in its own `state.json`, so do not set it here. Values here win over
        the shorthand options. Home Manager records the leaf keys it wrote in
        `$XDG_STATE_HOME/rex-rune/nix-managed.json` and removes the ones you
        later drop, so Rune falls back to its default for them. Rune reads
        `workspace.json` at startup only: restart it after activation. Only
        set keys that differ from Rune's defaults.
      '';
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.rex-rune or null;
      defaultText = lib.literalExpression "inputs.rex-rune.packages.\${pkgs.stdenv.hostPlatform.system}.rex-rune or null";
      description = "Rex Rune package from the pinned upstream flake (Linux only).";
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    modules.desktop.terminal.rex-rune.settings.terminal.copy_on_selection = lib.mkDefault true;

    home.packages = lib.optionals (cfg.package != null) [cfg.package];

    xdg.configFile = lib.mkIf (cfg.theme != null) {
      "ghostty/themes/${cfg.theme}".source = "${pkgs.ghostty}/share/ghostty/themes/${cfg.theme}";
    };

    home.activation.rexRuneWorkspace = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${lib.getExe pkgs.python3} ${./merge-workspace.py} \
        ${lib.escapeShellArg "${config.xdg.configHome}/rex-rune/workspace.json"} \
        ${lib.escapeShellArg "${config.xdg.stateHome}/rex-rune/nix-managed.json"} \
        ${lib.escapeShellArg (builtins.toJSON request)}
    '';
  };
}
