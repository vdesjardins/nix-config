{
  flake,
  system,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  module = ../default.nix;
  niri = ../../../window-managers/niri;

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/switchblade";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "switchblade"];
      explicitDeps = [niri];
    };

  evaluate = enable:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        niri
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.switchblade.enable = enable;
        }
      ];
    }).config;

  enabled = evaluate true;
  disabled = evaluate false;
  binds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  service = enabled.systemd.user.services.switchblade;
  package = flake.packages.${system}.switchblade;
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok;

    enabled-on-vince-v = flake.homeConfigurations."vince@v".config.modules.desktop.extensions.switchblade.enable;

    disabled-removes-package = !(builtins.elem package disabled.home.packages);
    disabled-removes-service = !(disabled.systemd.user.services ? switchblade);
    disabled-removes-keybinding = !(binds disabled ? "Mod+Alt+Space");

    enabled-installs-package = builtins.elem package enabled.home.packages;
    enabled-starts-in-background = lib.hasSuffix "/bin/switchblade --background" (toString service.Service.ExecStart);
    enabled-follows-graphical-session =
      service.Install.WantedBy
      == ["graphical-session.target"]
      && service.Unit.PartOf == ["graphical-session.target"];
    enabled-binds-toggle =
      (binds enabled)."Mod+Alt+Space".action.spawn
      == [(lib.getExe package) "--toggle"];
  };

  # The derivation's versionCheckHook runs the patched binary.
  checks.package = package;
}
