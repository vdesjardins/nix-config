{
  flake,
  pkgs,
  ...
}: let
  evaluate = enable:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        ../.
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.gaming.dolphin.enable = enable;
        }
      ];
    }).config;
  enabled = evaluate true;
  disabled = evaluate false;
  runner = "lutris/runners/dolphin.yml";
in {
  systems = ["x86_64-linux"];
  assertions = {
    installs-emulator = builtins.elem pkgs.dolphin-emu enabled.home.packages;
    disabled-removes-emulator = !(builtins.elem pkgs.dolphin-emu disabled.home.packages);
    disabled-removes-runner = !(builtins.hasAttr runner disabled.xdg.configFile);
  };
  checks.runner = pkgs.runCommand "dolphin-runner" {} ''
    executable=$(${pkgs.yq-go}/bin/yq -r '.dolphin.runner_executable' ${enabled.xdg.configFile.${runner}.source})
    test "$executable" = '${pkgs.dolphin-emu}/bin/dolphin-emu'
    test -x "$executable"
    touch "$out"
  '';
}
