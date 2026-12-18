{
  flake,
  pkgs,
  ...
}: let
  evaluate = settings:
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
          modules.shell.tools.btop = settings;
        }
      ];
    }).config.programs.btop;
  native = evaluate {enable = true;};
in {
  systems = ["x86_64-linux"];
  assertions = {
    enable-alone = native.enable && native.settings.vim_keys && !(native.settings ? color_theme);
    preserves-role-theme =
      (evaluate {
        enable = true;
        color-scheme = "tokio-night";
      }).settings.color_theme
      == "tokio-night";
    disabled-by-default = !(evaluate {}).enable;
  };
}
