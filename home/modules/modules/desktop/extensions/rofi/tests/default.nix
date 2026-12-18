{
  flake,
  pkgs,
  lib,
  system,
  ...
}: let
  evaluate = options:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        ../.
        ../../../window-managers/hyprland
        ../../../window-managers/niri
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.rofi = {font = "monospace 10";} // options;
        }
      ];
    }).config;
  enabled = evaluate {enable = true;};
in {
  systems = ["x86_64-linux"];
  assertions = {
    standalone-terminal = enabled.programs.rofi.terminal == lib.getExe pkgs.ghostty;
    terminal-can-be-overridden =
      (evaluate {
        enable = true;
        terminal = "custom-terminal";
      }).programs.rofi.terminal
      == "custom-terminal";
    disabled = !(evaluate {}).programs.rofi.enable;
  };
}
