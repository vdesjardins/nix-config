{
  flake,
  lib,
  pkgs,
  ...
}: let
  base = flake.homeConfigurations."vince@v";

  withoutOptionalContributors = base.extendModules {
    modules = [
      {
        modules = {
          desktop = {
            tools = {
              ocr.enable = lib.mkForce false;
              satty.enable = lib.mkForce false;
              screen-recorder.enable = lib.mkForce false;
            };
            extensions = {
              desktop-toggles.enable = lib.mkForce false;
              rofi.enable = lib.mkForce false;
            };
          };
          ai.tools.hex.enable = lib.mkForce false;
        };
      }
    ];
  };

  withEdgeCases = base.extendModules {
    modules = [
      {
        modules.desktop.window-managers.niri.keybindings = {
          "Mod+F11" = {
            title = "Hidden Test";
            hidden = true;
            action.toggle-overview = {};
          };
          "Mod+F12" = {
            action.toggle-overview = {};
          };
        };
      }
    ];
  };

  registry = home: home.config.modules.desktop.window-managers.niri.keybindings;
  binds = home: home.config.wayland.windowManager.niri.settings.binds;
  hasInBoth = key: home: (registry home) ? ${key} && (binds home) ? ${key};
  absentFromBoth = key: home: !((registry home) ? ${key}) && !((binds home) ? ${key});
in {
  systems = lib.platforms.linux;

  checks.focus-default-workspace =
    pkgs.runCommand "niri-focus-default-workspace" {nativeBuildInputs = [pkgs.jq];} ''
      bash ${./focus-default-workspace.sh} ${../focus-default-workspace.sh}
      touch $out
    '';

  checks.workspace-moves-keep-focus = pkgs.runCommand "niri-workspace-moves-keep-focus" {} ''
    config=${base.config.xdg.configFile."niri/config.kdl".source}
    ${lib.getExe pkgs.niri} validate -c "$config"
    moves=$(grep -E '^[[:space:]]*move-(column|window)-to-workspace' "$config")
    test "$(wc -l <<< "$moves")" -eq 13
    if grep -v 'focus=false' <<< "$moves"; then
      exit 1
    fi
    touch $out
  '';

  assertions = {
    gtkPortalDialogsFloat =
      lib.hasInfix ''
        window-rule {
            match app-id="^xdg-desktop-portal-gtk$"
            open-floating true
        }
      ''
      base.config.wayland.windowManager.niri.extraConfig;

    verticalMonitorDefaultsToWorkspaceTen =
      lib.hasInfix
      ''niri-focus-default-workspace" "DP-2" "10"''
      base.config.wayland.windowManager.niri.extraConfig;

    resizeStepsFineAndCoarseWithShift =
      lib.all ({
        key,
        action,
        sign,
      }:
        (binds base)."Mod+Alt+${key}".${action}
        == "${sign}10"
        && (binds base)."Mod+Alt+Shift+${key}".${action} == "${sign}50")
      [
        {
          key = "H";
          action = "set-column-width";
          sign = "-";
        }
        {
          key = "L";
          action = "set-column-width";
          sign = "+";
        }
        {
          key = "J";
          action = "set-window-height";
          sign = "+";
        }
        {
          key = "K";
          action = "set-window-height";
          sign = "-";
        }
      ];

    hotkeyOverlayHygiene =
      base.config.wayland.windowManager.niri.settings.hotkey-overlay.skip-at-startup
      == {}
      && base.config.wayland.windowManager.niri.settings.hotkey-overlay.hide-not-bound == {};

    coreBindCompiles =
      hasInBoth "Mod+H" base
      && (binds base)."Mod+H"._props.hotkey-overlay-title == "Focus Left"
      && (binds base)."Mod+H".focus-column-or-monitor-left == {};

    propsMergeWithTitle =
      hasInBoth "XF86AudioRaiseVolume" base
      && (binds base)."XF86AudioRaiseVolume"._props.allow-when-locked == true
      && (binds base)."XF86AudioRaiseVolume"._props.hotkey-overlay-title == "Raise Volume";

    contributorsRegisteredAndCompiled =
      hasInBoth "Mod+Space" base
      && hasInBoth "Mod+W" base
      && hasInBoth "Mod+Ctrl+Print" base
      && hasInBoth "Mod+Shift+Print" base
      && hasInBoth "Alt+Print" base
      && hasInBoth "Mod+Ctrl+O" base
      && (
        if base.config.modules.ai.tools.hex.enable
        then
          hasInBoth "Alt+Space" base
          && (binds base)."Alt+Space"._props.repeat == false
          && (binds base)."Alt+Space"._props.allow-inhibiting == false
          && (binds base)."Alt+Space"._props.hotkey-overlay-title == "Toggle Hex Dictation"
        else absentFromBoth "Alt+Space" base
      );

    disablingContributorsRemovesFromRegistryAndBinds =
      absentFromBoth "Mod+Ctrl+Print" withoutOptionalContributors
      && absentFromBoth "Mod+Shift+Print" withoutOptionalContributors
      && absentFromBoth "Alt+Print" withoutOptionalContributors
      && absentFromBoth "Alt+Space" withoutOptionalContributors
      && absentFromBoth "Mod+Ctrl+O" withoutOptionalContributors
      && absentFromBoth "Mod+Space" withoutOptionalContributors
      && absentFromBoth "Mod+W" withoutOptionalContributors;

    hiddenSetsNullOverlayTitle =
      hasInBoth "Mod+F11" withEdgeCases
      && (binds withEdgeCases)."Mod+F11"._props.hotkey-overlay-title == null;

    untitledWithoutPropsOmitsProps =
      hasInBoth "Mod+F12" withEdgeCases
      && !((binds withEdgeCases)."Mod+F12" ? _props);

    systemAndBuiltinShortcutsDeclared =
      hasInBoth "Mod+Shift+E" base
      && (registry base)."Mod+Shift+E".category == "System & Overlays"
      && hasInBoth "Mod+Shift+P" base
      && (registry base)."Mod+Shift+P".category == "System & Overlays"
      && hasInBoth "Mod+Escape" base
      && (binds base)."Mod+Escape"._props.allow-inhibiting == false
      && hasInBoth "Mod+Shift+M" base
      && (registry base)."Mod+Shift+M".category == "Windows & Layout"
      && hasInBoth "Mod+C" base
      && hasInBoth "Mod+Ctrl+V" base
      && hasInBoth "Mod+Ctrl+H" base
      && hasInBoth "Mod+Ctrl+Shift+H" base
      && hasInBoth "Mod+Tab" base
      && hasInBoth "Mod+Page_Down" base
      && hasInBoth "XF86AudioPlay" base
      && (binds base)."XF86AudioPlay"._props.allow-when-locked == true
      && hasInBoth "XF86AudioNext" base
      && hasInBoth "XF86AudioPrev" base;
  };
}
