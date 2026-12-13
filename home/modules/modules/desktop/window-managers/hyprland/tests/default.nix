{
  flake,
  lib,
  pkgs,
  ...
}: let
  vinceVConfig = flake.homeConfigurations."vince@v".config;
  vinceFalconConfig = flake.homeConfigurations."vince@falcon".config;

  disabledConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.desktop.window-managers.hyprland.enable = lib.mkForce false;
        }
      ];
    }).config;

  vinceVLua = vinceVConfig.xdg.configFile."hypr/hyprland.lua".text;
  vinceFalconLua = vinceFalconConfig.xdg.configFile."hypr/hyprland.lua".text;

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
    vince-v-has-workspace-rules = lib.hasInfix "hl.workspace_rule(" vinceVLua;
    vince-v-has-monitors = lib.hasInfix "hl.monitor(" vinceVLua;
    vince-v-has-start-hook = lib.hasInfix ''hl.on("hyprland.start",'' vinceVLua;

    vince-falcon-has-terminal-bind = lib.hasInfix ''hl.bind("SUPER + return", (hl.dsp.exec_cmd("ghostty")))'' vinceFalconLua;
    vince-falcon-has-resize-submap = lib.hasInfix ''hl.define_submap("resize", function()'' vinceFalconLua;
  };

  checks.lua-syntax = pkgs.runCommand "hyprland-lua-syntax-check" {} ''
    set -euo pipefail
    ${pkgs.lua}/bin/luac -p ${pkgs.writeText "vince-v-hyprland.lua" vinceVLua}
    ${pkgs.lua}/bin/luac -p ${pkgs.writeText "vince-falcon-hyprland.lua" vinceFalconLua}
    touch "$out"
  '';
}
