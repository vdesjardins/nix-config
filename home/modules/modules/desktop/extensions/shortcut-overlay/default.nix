{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) listOf package str;

  cfg = config.modules.desktop.extensions.shortcut-overlay;
  niriCfg = config.modules.desktop.window-managers.niri;

  rendererScript = pkgs.writers.writePython3Bin "shortcut-overlay-render" {
    flakeIgnore = ["E501"];
  } (builtins.readFile ./render-shortcuts.py);

  mkOverlayLauncher = {
    name,
    prompt,
    entries,
  }: let
    catalogFile = pkgs.writeText "${name}-catalog.json" (builtins.toJSON {
      inherit (cfg) categoryOrder;
      inherit entries;
    });
  in
    pkgs.writeShellScriptBin name ''
      exec ${getExe rendererScript} \
        --catalog ${catalogFile} \
        --prompt ${lib.escapeShellArg prompt} \
        --rofi ${getExe cfg.launcherPackage} \
        --theme-str ${lib.escapeShellArg cfg.themeStr}
    '';

  niriBin = getExe pkgs.niri;
  overlayTrigger = "Mod+Shift+Slash";

  compileNiriAction = actionAttrs: let
    actionNames = lib.filter (k: k != "_props") (lib.attrNames actionAttrs);
  in
    if actionNames == []
    then {}
    else let
      actionName = builtins.head actionNames;
      actionVal = actionAttrs.${actionName};
      isExcluded =
        cfg.safetyFilter.enable
        && lib.elem actionName cfg.safetyFilter.excludedActions;
    in
      if isExcluded
      then {}
      else if actionName == "spawn"
      then
        if builtins.isList actionVal
        then {exec = map toString actionVal;}
        else if builtins.isString actionVal
        then {exec = [actionVal];}
        else {}
      else if actionName == "spawn-sh"
      then
        if builtins.isString actionVal
        then {shell = actionVal;}
        else {}
      else let
        rawArgs =
          if actionVal == null || actionVal == {}
          then []
          else if builtins.isList actionVal
          then map toString actionVal
          else if builtins.isString actionVal || builtins.isInt actionVal || builtins.isFloat actionVal
          then [(toString actionVal)]
          else if builtins.isAttrs actionVal && (actionVal ? _args) && builtins.isList actionVal._args
          then map toString actionVal._args
          else [];
        cliArgs =
          if rawArgs != [] && lib.hasPrefix "-" (builtins.head rawArgs)
          then ["--"] ++ rawArgs
          else rawArgs;
      in {
        exec = [niriBin "msg" "action" actionName] ++ cliArgs;
      };

  # Convert declarative Niri registry entries into catalog entries.
  # Note: deliberately avoids reading `bind.action` for `overlayTrigger` so
  # overriding `Mod+Shift+Slash.action` with the generated launcher cannot
  # recurse or self-relaunch.
  niriRegistryEntries = lib.mapAttrsToList (key: bind:
    {
      inherit key;
      title =
        if bind.title != null
        then bind.title
        else key;
      inherit (bind) category keywords hidden;
    }
    // lib.optionalAttrs (key != overlayTrigger && (bind.executable or true)) (compileNiriAction bind.action))
  niriCfg.keybindings;

  # Fallback for any unmigrated raw binds in wayland.windowManager.niri.settings.binds.
  rawNiriBinds =
    lib.filterAttrs (key: _: !(niriCfg.keybindings ? ${key}))
    config.wayland.windowManager.niri.settings.binds;

  niriFallbackEntries = lib.mapAttrsToList (key: bind: let
    props = bind._props or {};
    hasExplicitTitle = props ? hotkey-overlay-title;
    rawTitle = props.hotkey-overlay-title or null;
    actionNames = lib.filter (k: k != "_props") (lib.attrNames bind);
    inferredTitle =
      if hasExplicitTitle && rawTitle != null
      then rawTitle
      else if actionNames != []
      then builtins.head actionNames
      else key;
  in
    {
      inherit key;
      title = inferredTitle;
      category = "Other";
      keywords = actionNames;
      hidden = hasExplicitTitle && rawTitle == null;
    }
    // lib.optionalAttrs (key != overlayTrigger) (compileNiriAction bind))
  rawNiriBinds;

  niriOverlayBin = mkOverlayLauncher {
    name = "niri-shortcut-overlay";
    prompt = "Niri Shortcuts";
    entries = niriRegistryEntries ++ niriFallbackEntries;
  };
in {
  options.modules.desktop.extensions.shortcut-overlay = {
    enable = mkEnableOption "searchable Rofi shortcut overlay";

    launcherPackage = mkOption {
      type = package;
      default =
        if config.programs.rofi.enable
        then config.programs.rofi.finalPackage
        else pkgs.rofi;
      defaultText = lib.literalExpression "if config.programs.rofi.enable then config.programs.rofi.finalPackage else pkgs.rofi";
      description = "Rofi package used to render the searchable shortcut overlay.";
    };

    categoryOrder = mkOption {
      type = listOf str;
      default = [
        "Navigation"
        "Windows & Layout"
        "Workspaces"
        "Applications"
        "Screenshots & Capture"
        "System & Overlays"
        "Media & Hardware"
        "Other"
      ];
      description = "Display order for shortcut categories in the overlay.";
    };

    themeStr = mkOption {
      type = str;
      default = "window { width: 70%; } listview { lines: 18; }";
      description = "Rofi -theme-str override for responsive sizing across landscape and portrait outputs.";
    };

    safetyFilter = {
      enable = mkEnableOption "excluding destructive or context-sensitive actions from execute-on-select";

      excludedActions = mkOption {
        type = listOf str;
        default = [
          "close-window"
          "quit"
          "power-off-monitors"
        ];
        description = "Action names omitted from execute-on-select when safetyFilter.enable is true.";
      };
    };

    rendererPackage = mkOption {
      type = package;
      readOnly = true;
      internal = true;
      default = rendererScript;
      description = "Shared compositor-agnostic Rofi shortcut renderer executable.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = lib.mkIf niriCfg.enable [niriOverlayBin];

    modules.desktop.window-managers.niri.keybindings."Mod+Shift+Slash".action = lib.mkForce {
      spawn = [(getExe niriOverlayBin)];
    };
  };
}
