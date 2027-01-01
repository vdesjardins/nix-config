{
  flake,
  system,
  pkgs,
  lib,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  bindings = cfg: cfg.modules.desktop.window-managers;
  independence = harness.checkModule {
    name = "dunst";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "extensions" "dunst"];
    explicitDeps = [
      ../../../window-managers/niri/default.nix
      ../../../window-managers/hyprland/default.nix
    ];
    extraEnableConfig.modules.desktop.extensions.dunst = {
      font = "monospace 10";
      settings = {};
    };
    extraProjection = cfg: {
      niriKeys = builtins.attrNames (bindings cfg).niri.keybindings;
      hyprlandKeys = builtins.attrNames (bindings cfg).hyprland.keybindings;
    };
  };
  cfg = flake.homeConfigurations."vince@v".config;
  dunstctl = lib.getExe' cfg.services.dunst.package "dunstctl";
  fixture = skipDesktops:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs lib;
      modules = [
        ../default.nix
        ../../../window-managers/niri/default.nix
        ../../../window-managers/hyprland/default.nix
        {
          home = {
            username = "dunst-test";
            homeDirectory = "/home/dunst-test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.dunst = {
            enable = true;
            font = "monospace 10";
            settings = {};
            inherit skipDesktops;
          };
        }
      ];
    })
    .config;
  everywhere = fixture [];
  offNiri = fixture ["niri"];
  notificationKeys = ["Mod+Ctrl+Space" "Mod+Ctrl+Grave"];
  fixtureDunstctl = lib.getExe' everywhere.services.dunst.package "dunstctl";
  hyprBinds = cfg.wayland.windowManager.hyprland.settings.bind;
  hasHyprBind = key: command:
    lib.any (bind: let
      args = bind._args or [];
    in
      builtins.length args
      >= 2
      && builtins.head args == key
      && builtins.elemAt args 1 == lib.generators.mkLuaInline "hl.dsp.exec_cmd(${lib.generators.toLua {} "${dunstctl} ${command}"})")
    hyprBinds;
in {
  systems = lib.platforms.linux;
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    niriBindings =
      (bindings everywhere).niri.keybindings."Mod+Ctrl+Space".action.spawn
      == [fixtureDunstctl "close-all"]
      && (bindings everywhere).niri.keybindings."Mod+Ctrl+Grave".action.spawn == [fixtureDunstctl "history-pop"];
    unconditionalByDefault = !(everywhere.systemd.user.services.dunst.Unit ? ConditionEnvironment);
    skippingNiri =
      offNiri.systemd.user.services.dunst.Unit.ConditionEnvironment
      == ["!XDG_CURRENT_DESKTOP=niri"]
      && lib.all (key: !((bindings offNiri).niri.keybindings ? ${key})) notificationKeys
      && (bindings offNiri).hyprland.keybindings ? "SUPER + CTRL + space";
    hyprlandBindings =
      hasHyprBind "SUPER + CTRL + space" "close-all"
      && hasHyprBind "SUPER + CTRL + grave" "history-pop";
    modernDunstConfig =
      cfg.services.dunst.settings.global.data.notification_limit
      == 5
      && cfg.services.dunst.settings.global.data.height == "(0, 300)"
      && cfg.services.dunst.settings.global.data.offset == "(10, 30)";
  };
  checks = {
    burst =
      pkgs.runCommand "dunst-notification-burst" {
        nativeBuildInputs = [cfg.services.dunst.package pkgs.dbus pkgs.xorg-server];
      } ''
        timeout 30 bash ${./burst.sh} ${cfg.xdg.configFile."dunst/dunstrc".source}
        touch "$out"
      '';
    wayland-burst =
      pkgs.runCommand "dunst-wayland-notification-burst" {
        nativeBuildInputs = [
          cfg.services.dunst.package
          cfg.wayland.windowManager.niri.package
          pkgs.dbus
          pkgs.sway-unwrapped
        ];
        __EGL_VENDOR_LIBRARY_FILENAMES = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";
        LIBGL_DRIVERS_PATH = "${pkgs.mesa}/lib/dri";
        GBM_BACKENDS_PATH = "${pkgs.mesa}/lib/gbm";
      } ''
        timeout 30 bash ${./wayland-burst.sh} ${cfg.xdg.configFile."dunst/dunstrc".source}
        touch "$out"
      '';
  };
}
