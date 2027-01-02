{
  flake,
  system,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  module = ../default.nix;
  switchbladePicker = ../../switchblade-picker;
  switchblade = ../../switchblade;
  niri = ../../../window-managers/niri;
  hyprland = ../../../window-managers/hyprland;
  switchbladePkg = flake.packages.${system}.switchblade;

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/niri-window-switcher";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "niri-window-switcher"];
      explicitDeps = [switchbladePicker switchblade niri hyprland];
    };

  evaluate = {
    switcher ? {},
    pickerEnable ? true,
  }:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        switchbladePicker
        switchblade
        niri
        hyprland
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions = {
            switchblade-picker.enable = pickerEnable;
            niri-window-switcher = switcher;
          };
        }
      ];
    }).config;

  enabled = evaluate {switcher.enable = true;};
  enabledNoPicker = evaluate {
    switcher.enable = true;
    pickerEnable = false;
  };
  enabledNoKeybinding = evaluate {
    switcher = {
      enable = true;
      keybinding = null;
    };
  };
  disabled = evaluate {switcher.enable = false;};
  host = flake.homeConfigurations."vince@v".config;

  pickers = cfg: cfg.modules.desktop.extensions.switchblade-picker.pickers;
  niriBinds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  hostBinds = host.wayland.windowManager.niri.settings.binds;
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok;

    disabled-by-default = !(evaluate {}).modules.desktop.extensions.niri-window-switcher.enable;

    disabled-unregisters-picker-and-binding =
      !((pickers disabled) ? niri-windows)
      && !((niriBinds disabled) ? "Mod+Alt+W");

    enabled-registers-picker-and-binding =
      (pickers enabled) ? niri-windows
      && (pickers enabled).niri-windows.runCommand
      == [(lib.getExe pkgs.niri) "msg" "action" "focus-window" "--id" "{id}"]
      && (niriBinds enabled)."Mod+Alt+W".action.spawn
      == [(lib.getExe switchbladePkg) "run" "ext:picker/niri-windows" "--reveal"];

    disabling-picker-drops-side-effects =
      (pickers enabledNoPicker) ? niri-windows
      && !((niriBinds enabledNoPicker) ? "Mod+Alt+W")
      && !(enabledNoPicker.systemd.user.sockets ? switchblade-picker)
      && !(enabledNoPicker.systemd.user.services ? switchblade-picker);

    null-keybinding-omits-niri-bind =
      (pickers enabledNoKeybinding) ? niri-windows
      && !((niriBinds enabledNoKeybinding) ? "Mod+Alt+W");

    vince-v-enables-switcher-and-keeps-rofi-rollback =
      host.modules.desktop.extensions.niri-window-switcher.enable
      && host.modules.desktop.extensions.switchblade-picker.enable
      && (pickers host) ? niri-windows
      && hostBinds."Mod+Alt+W".spawn
      == [(lib.getExe switchbladePkg) "run" "ext:picker/niri-windows" "--reveal"]
      && lib.hasSuffix "/bin/rofi" (builtins.head hostBinds."Mod+W".spawn);
  };

  checks = {
    window-switcher-list =
      pkgs.runCommand "niri-window-switcher-list" {nativeBuildInputs = [pkgs.jq];} ''
        bash ${./window-switcher-list.sh} ${../window-switcher-list.sh}
        touch "$out"
      '';
  };
}
