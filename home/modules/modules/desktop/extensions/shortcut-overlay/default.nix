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
  hyprlandCfg = config.modules.desktop.window-managers.hyprland;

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
  hyprctlBin = "${pkgs.hyprland}/bin/hyprctl";
  overlayTrigger = "Mod+Shift+Slash";
  hyprlandOverlayTrigger = "SUPER + SHIFT + Slash";

  hyprlandDirectionMap = {
    left = "l";
    right = "r";
    up = "u";
    down = "d";
  };

  isHyprlandActionExcluded = actionNames:
    cfg.safetyFilter.enable
    && lib.any (name: lib.elem name cfg.safetyFilter.excludedActions) actionNames;

  compileHyprlandLuaAction = actionStr: let
    focusDir = builtins.match ''hl\.dsp\.focus\([{] direction = "([a-z]+)" [}]\)'' actionStr;
    moveDir = builtins.match ''hl\.dsp\.window\.move\([{] direction = "([a-z]+)" [}]\)'' actionStr;
    focusWs = builtins.match ''hl\.dsp\.focus\([{] workspace = ([0-9]+) [}]\)'' actionStr;
    moveWsSilent = builtins.match ''hl\.dsp\.window\.move\([{] workspace = "?([^",}]+)"?, silent = true [}]\)'' actionStr;
    layoutCmd = builtins.match ''hl\.dsp\.layout\("([^"]+)"\)'' actionStr;
    toggleSpecial = builtins.match ''hl\.dsp\.workspace\.toggle_special\("([^"]+)"\)'' actionStr;
    submapCmd = builtins.match ''hl\.dsp\.submap\("([^"]+)"\)'' actionStr;
    resizeRel = builtins.match ''hl\.dsp\.window\.resize\([{] x = (-?[0-9]+), y = (-?[0-9]+), relative = true [}]\)'' actionStr;
  in
    if focusDir != null && (hyprlandDirectionMap ? ${builtins.head focusDir})
    then ["movefocus" hyprlandDirectionMap.${builtins.head focusDir}]
    else if moveDir != null && (hyprlandDirectionMap ? ${builtins.head moveDir})
    then ["movewindow" hyprlandDirectionMap.${builtins.head moveDir}]
    else if focusWs != null
    then ["workspace" (builtins.head focusWs)]
    else if moveWsSilent != null
    then ["movetoworkspacesilent" (builtins.head moveWsSilent)]
    else if layoutCmd != null
    then [(builtins.head layoutCmd)]
    else if actionStr == "hl.dsp.window.pseudo()"
    then ["pseudo"]
    else if actionStr == ''hl.dsp.window.float({ action = "toggle" })''
    then ["togglefloating"]
    else if toggleSpecial != null
    then ["togglespecialworkspace" (builtins.head toggleSpecial)]
    else if actionStr == "hl.dsp.window.fullscreen()"
    then ["fullscreen"]
    else if actionStr == "hl.dsp.window.center()"
    then ["centerwindow"]
    else if actionStr == "hl.dsp.window.close()"
    then ["killactive"]
    else if submapCmd != null
    then ["submap" (builtins.head submapCmd)]
    else if resizeRel != null
    then ["resizeactive" "${builtins.elemAt resizeRel 0} ${builtins.elemAt resizeRel 1}"]
    else null;

  compileHyprlandAction = bind:
    if bind.exec != null
    then let
      execExcluded =
        (lib.hasInfix "hyprctl dispatch exit" bind.exec && isHyprlandActionExcluded ["exit" "quit"])
        || (lib.hasInfix "compositor-dpms off" bind.exec && isHyprlandActionExcluded ["dpms" "power-off-monitors"]);
    in
      if execExcluded
      then {}
      else {shell = bind.exec;}
    else if bind.action != null
    then let
      dispatchArgs = compileHyprlandLuaAction bind.action;
      dispatcher =
        if dispatchArgs != null
        then builtins.head dispatchArgs
        else "";
      actionExcluded =
        dispatchArgs
        != null
        && isHyprlandActionExcluded (
          [dispatcher]
          ++ lib.optional (dispatcher == "killactive") "close-window"
          ++ lib.optional (dispatcher == "exit") "quit"
        );
    in
      if dispatchArgs == null || actionExcluded
      then {}
      else {exec = [hyprctlBin "dispatch"] ++ dispatchArgs;}
    else {};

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
        # KDL properties are `--name value` options on the CLI.
        flagArgs = lib.concatLists (lib.mapAttrsToList (name: value: [
          "--${name}"
          (
            if builtins.isBool value
            then lib.boolToString value
            else toString value
          )
        ]) (actionVal._props or {}));
        positionalArgs =
          if rawArgs != [] && lib.hasPrefix "-" (builtins.head rawArgs)
          then ["--"] ++ rawArgs
          else rawArgs;
        cliArgs = flagArgs ++ positionalArgs;
      in {
        exec = [niriBin "msg" "action" actionName] ++ cliArgs;
      };

  # Convert declarative Niri registry entries into catalog entries.
  # Note: deliberately avoids reading `bind.action` for `overlayTrigger` so
  # overriding `Mod+Shift+Slash.action` with the generated launcher cannot
  # recurse or self-relaunch.
  niriRegistryEntries =
    lib.mapAttrsToList (key: bind:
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

  niriFallbackEntries =
    lib.mapAttrsToList (key: bind: let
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

  # Convert declarative Hyprland registry entries into catalog entries.
  # Note: deliberately avoids reading `bind.exec`/`bind.action` for
  # `hyprlandOverlayTrigger` so overriding `"SUPER + SHIFT + Slash".exec` with
  # the generated launcher cannot recurse or self-relaunch.
  hyprlandRegistryEntries =
    lib.mapAttrsToList (name: bind: let
      key =
        if bind.key != null
        then bind.key
        else name;
    in
      {
        inherit key;
        title =
          if bind.title != null
          then bind.title
          else key;
        inherit (bind) category keywords hidden;
      }
      // lib.optionalAttrs (name != hyprlandOverlayTrigger && key != hyprlandOverlayTrigger && (bind.executable or true)) (compileHyprlandAction bind))
    hyprlandCfg.keybindings;

  hyprlandOverlayBin = mkOverlayLauncher {
    name = "hyprland-shortcut-overlay";
    prompt = "Hyprland Shortcuts";
    entries = hyprlandRegistryEntries;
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
      default = "listview { lines: 18; }";
      description = "Rofi -theme-str override for the shortcut overlay.";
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
    home.packages =
      lib.optional niriCfg.enable niriOverlayBin
      ++ lib.optional hyprlandCfg.enable hyprlandOverlayBin;

    modules.desktop.window-managers.niri.keybindings."Mod+Shift+Slash".action = lib.mkForce {
      spawn = [(getExe niriOverlayBin)];
    };

    modules.desktop.window-managers.hyprland.keybindings."SUPER + SHIFT + Slash".exec =
      lib.mkForce (getExe hyprlandOverlayBin);
  };
}
