{
  flake,
  lib,
  pkgs,
  ...
}: let
  vinceV = flake.homeConfigurations."vince@v";
  vinceVConfig = vinceV.config;
  vinceFalconConfig = flake.homeConfigurations."vince@falcon".config;

  disabledConfig =
    (vinceV.extendModules {
      modules = [
        {
          modules.desktop.window-managers.hyprland.enable = lib.mkForce false;
        }
      ];
    }).config;

  withoutOptionalContributors =
    (vinceV.extendModules {
      modules = [
        {
          modules.desktop = {
            tools = {
              ocr.enable = lib.mkForce false;
              satty.enable = lib.mkForce false;
              screen-recorder.enable = lib.mkForce false;
            };
            extensions = {
              desktop-toggles.enable = lib.mkForce false;
              rofi.enable = lib.mkForce false;
              switchblade.clipboardHistory.enable = lib.mkForce false;
            };
          };
        }
      ];
    }).config;

  withEdgeCases =
    (vinceV.extendModules {
      modules = [
        {
          modules.desktop.window-managers.hyprland.keybindings = {
            "SUPER + F11" = {
              title = "Hidden Test";
              hidden = true;
              action = "hl.dsp.window.fullscreen()";
            };
            "SUPER + F12:release" = {
              key = "SUPER + F12";
              title = "Key Override Test";
              opts = {release = true;};
              exec = "true";
            };
          };
        }
      ];
    }).config;

  vinceVLua = vinceVConfig.xdg.configFile."hypr/hyprland.lua".text;
  vinceFalconLua = vinceFalconConfig.xdg.configFile."hypr/hyprland.lua".text;
  edgeCasesLua = withEdgeCases.xdg.configFile."hypr/hyprland.lua".text;

  registry = cfg: cfg.modules.desktop.window-managers.hyprland.keybindings;
  binds = cfg: cfg.wayland.windowManager.hyprland.settings.bind;
  hasCompiledKey = key: cfg: builtins.any (b: (builtins.head (b._args or [""])) == key) (binds cfg);
  hasInBoth = key: cfg: (registry cfg) ? ${key} && hasCompiledKey key cfg;
  absentFromBoth = key: cfg: !((registry cfg) ? ${key}) && !(hasCompiledKey key cfg);

  hasLuaFile = cfg:
    (cfg.xdg.configFile ? "hypr/hyprland.lua")
    && cfg.xdg.configFile."hypr/hyprland.lua".enable;

  hasHyprlangFile = cfg:
    (cfg.xdg.configFile ? "hypr/hyprland.conf")
    && cfg.xdg.configFile."hypr/hyprland.conf".enable;
in {
  systems = ["x86_64-linux"];

  assertions = {
    vince-v-uses-lua-config-type = vinceVConfig.wayland.windowManager.hyprland.configType == "lua";
    vince-falcon-uses-lua-config-type = vinceFalconConfig.wayland.windowManager.hyprland.configType == "lua";

    vince-v-generates-hyprland-lua = hasLuaFile vinceVConfig;
    vince-v-does-not-generate-hyprland-conf = !(hasHyprlangFile vinceVConfig);

    vince-falcon-generates-hyprland-lua = hasLuaFile vinceFalconConfig;
    vince-falcon-does-not-generate-hyprland-conf = !(hasHyprlangFile vinceFalconConfig);

    disabled-removes-hyprland-lua = !(hasLuaFile disabledConfig);
    disabled-does-not-generate-hyprland-conf = !(hasHyprlangFile disabledConfig);

    vince-v-has-rofi-bind = lib.hasInfix ''hl.bind("SUPER + SPACE", (hl.dsp.exec_cmd('' vinceVLua && lib.hasInfix "rofi -show drun" vinceVLua;
    vince-v-has-terminal-bind = lib.hasInfix ''hl.bind("SUPER + return", (hl.dsp.exec_cmd("ghostty")))'' vinceVLua;
    vince-v-has-ocr-bind = lib.hasInfix ''hl.bind("SUPER + CTRL + PRINT", (hl.dsp.exec_cmd('' vinceVLua && lib.hasInfix "ocr-region" vinceVLua;
    vince-v-has-resize-submap = lib.hasInfix ''hl.define_submap("resize", function()'' vinceVLua;
    vince-v-has-window-rules = lib.hasInfix "hl.window_rule(" vinceVLua;
    gtk-portal-dialogs-float =
      lib.any (rule: (rule.match.class or null) == "^xdg-desktop-portal-gtk$" && (rule.float or false))
      vinceVConfig.wayland.windowManager.hyprland.settings.window_rule;

    vince-v-has-workspace-rules = lib.hasInfix "hl.workspace_rule(" vinceVLua;
    vince-v-has-monitors = lib.hasInfix "hl.monitor(" vinceVLua;
    vince-v-has-start-hook = lib.hasInfix ''hl.on("hyprland.start",'' vinceVLua;

    vince-falcon-has-terminal-bind = lib.hasInfix ''hl.bind("SUPER + return", (hl.dsp.exec_cmd("ghostty")))'' vinceFalconLua;
    vince-falcon-has-resize-submap = lib.hasInfix ''hl.define_submap("resize", function()'' vinceFalconLua;

    resize-steps-fine-and-coarse-with-shift = let
      resize = x: y: "hl.dsp.window.resize({ x = ${toString x}, y = ${toString y}, relative = true })";
      step = key: (registry vinceVConfig).${key}.action;
    in
      step "SUPER + ALT + h"
      == resize (-10) 0
      && step "SUPER + ALT + j" == resize 0 10
      && step "SUPER + ALT + k" == resize 0 (-10)
      && step "SUPER + ALT + l" == resize 10 0
      && step "SUPER + ALT + SHIFT + h" == resize (-50) 0
      && step "SUPER + ALT + SHIFT + j" == resize 0 50
      && step "SUPER + ALT + SHIFT + k" == resize 0 (-50)
      && step "SUPER + ALT + SHIFT + l" == resize 50 0
      && lib.hasInfix ''hl.bind("h", (${resize (-10) 0})'' vinceVLua
      && lib.hasInfix ''hl.bind("SHIFT + h", (${resize (-50) 0})'' vinceVLua;

    core-bind-registered-and-compiled =
      hasInBoth "SUPER + h" vinceVConfig
      && (registry vinceVConfig)."SUPER + h".title == "Focus Left"
      && (registry vinceVConfig)."SUPER + h".category == "Navigation";

    opts-compile-with-bind =
      hasInBoth "XF86AudioRaiseVolume" vinceVConfig
      && (registry vinceVConfig)."XF86AudioRaiseVolume".opts.locked == true
      && (registry vinceVConfig)."XF86AudioRaiseVolume".opts.repeating == true;

    contributors-registered-and-compiled =
      hasInBoth "SUPER + SPACE" vinceVConfig
      && hasInBoth "SUPER + W" vinceVConfig
      && hasInBoth "SUPER + CTRL + PRINT" vinceVConfig
      && hasInBoth "SUPER + SHIFT + PRINT" vinceVConfig
      && hasInBoth "ALT + PRINT" vinceVConfig
      && hasInBoth "SUPER + CTRL + O" vinceVConfig
      && hasInBoth "SUPER + SHIFT + C" vinceVConfig;

    disabling-contributors-removes-from-registry-and-binds =
      absentFromBoth "SUPER + CTRL + PRINT" withoutOptionalContributors
      && absentFromBoth "SUPER + SHIFT + PRINT" withoutOptionalContributors
      && absentFromBoth "ALT + PRINT" withoutOptionalContributors
      && absentFromBoth "SUPER + CTRL + O" withoutOptionalContributors
      && absentFromBoth "SUPER + SPACE" withoutOptionalContributors
      && absentFromBoth "SUPER + W" withoutOptionalContributors
      && absentFromBoth "SUPER + SHIFT + C" withoutOptionalContributors;

    hidden-flag-preserved-and-compiled =
      hasInBoth "SUPER + F11" withEdgeCases
      && (registry withEdgeCases)."SUPER + F11".hidden == true;

    key-override-compiles-with-overridden-key =
      (registry withEdgeCases) ? "SUPER + F12:release"
      && hasCompiledKey "SUPER + F12" withEdgeCases
      && lib.hasInfix ''hl.bind("SUPER + F12", (hl.dsp.exec_cmd("true")), {'' edgeCasesLua;

    system-and-builtin-shortcuts-declared =
      hasInBoth "SUPER + SHIFT + E" vinceVConfig
      && (registry vinceVConfig)."SUPER + SHIFT + E".category == "Session"
      && hasInBoth "SUPER + CTRL + SHIFT + P" vinceVConfig
      && (registry vinceVConfig)."SUPER + CTRL + SHIFT + P".category == "Session"
      && hasInBoth "SUPER + SHIFT + M" vinceVConfig
      && (registry vinceVConfig)."SUPER + SHIFT + M".category == "Window Management"
      && hasInBoth "SUPER + CTRL + C" vinceVConfig
      && hasInBoth "SUPER + CTRL + h" vinceVConfig
      && hasInBoth "SUPER + CTRL + SHIFT + h" vinceVConfig
      && hasInBoth "SUPER + TAB" vinceVConfig
      && hasInBoth "SUPER + Page_Down" vinceVConfig
      && hasInBoth "XF86AudioPlay" vinceVConfig
      && (registry vinceVConfig)."XF86AudioPlay".opts.locked == true
      && hasInBoth "XF86AudioNext" vinceVConfig
      && hasInBoth "XF86AudioPrev" vinceVConfig;
  };

  checks.lua-syntax = pkgs.runCommand "hyprland-lua-syntax-check" {} ''
    set -euo pipefail
    ${pkgs.lua}/bin/luac -p ${pkgs.writeText "vince-v-hyprland.lua" vinceVLua}
    ${pkgs.lua}/bin/luac -p ${pkgs.writeText "vince-falcon-hyprland.lua" vinceFalconLua}
    touch "$out"
  '';
}
