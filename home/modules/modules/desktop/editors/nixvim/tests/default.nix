{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evaluate = modules:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules =
        [
          flake.inputs.nixvim.homeModules.nixvim
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
          }
        ]
        ++ modules;
    }).config;
  baseline = evaluate [];
  disabled = evaluate [../.];
  enabled = evaluate [../. {modules.desktop.editors.nixvim.enable = true;}];
  packageNames = cfg: map lib.getName cfg.home.packages;
in {
  systems = ["x86_64-linux"];
  assertions = {
    disabled-packages = packageNames disabled == packageNames baseline;
    disabled-home-files = builtins.attrNames disabled.home.file == builtins.attrNames baseline.home.file;
    enabled-dictionary = enabled.home.file ? ".config/dictionaries/english-words.txt";
    enabled-matchup-query = enabled.xdg.configFile ? "nvim/queries/nix/matchup.scm";
    enabled-shell-tools = builtins.elem "shellharden" (packageNames enabled);
  };
}
