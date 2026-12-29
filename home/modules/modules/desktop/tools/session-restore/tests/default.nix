{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  helper = flake.outPath + "/checks/module-independence-eval.nix";
  harness = import helper {inherit flake system;};
  modulePath = ../default.nix;
  identityPath = ../../../browsers/session-restore-identity/default.nix;
  firefoxPath = ../../../browsers/firefox/default.nix;
  explicitDeps = [identityPath firefoxPath];

  result = harness.checkModule {
    name = "session-restore";
    module = modulePath;
    optionPath = ["modules" "desktop" "tools" "session-restore"];
    inherit explicitDeps;
  };

  evalHome = extra:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs lib;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules =
        [
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
          }
          modulePath
        ]
        ++ explicitDeps
        ++ [extra];
    })
    .config;

  enable = {modules.desktop.tools.session-restore.enable = true;};
  with' = opts: {modules.desktop.tools.session-restore = {enable = true;} // opts;};

  defaults = evalHome enable;
  defaultJson = builtins.fromJSON defaults.xdg.configFile."desktop-session-restore/config.json".text;
  defaultUnit = defaults.systemd.user.services.desktop-session-restore;

  pinned = evalHome (with' {
    compositors = ["hyprland"];
    promptOnLogin = true;
    firefoxIdentity = true;
  });
  pinnedJson = builtins.fromJSON pinned.xdg.configFile."desktop-session-restore/config.json".text;

  # Another module contributing to the list without referencing this module's internals.
  merged = evalHome {
    imports = [
      (with' {excludeAppIds = ["waybar"];})
      {modules.desktop.tools.session-restore.excludeAppIds = ["rofi" "waybar"];}
    ];
  };
  mergedJson = builtins.fromJSON merged.xdg.configFile."desktop-session-restore/config.json".text;

  disabled = evalHome {modules.desktop.tools.session-restore.enable = false;};
in {
  systems = ["x86_64-linux"];

  checks.login-restore = pkgs.runCommand "session-restore-login-regressions" {} ''
    export PYTHONPATH="${flake.outPath}/packages/desktop-session-restore:${flake.outPath}/packages/desktop-session-restore/tests"
    ${pkgs.python3}/bin/python3 -m unittest discover -s ${./.} -v
    touch "$out"
  '';

  assertions = {
    independent = result.ok || throw (builtins.toJSON result);

    defaultsAreConservative =
      defaultJson.promptOnLogin
      == false
      && defaultJson.firefoxIdentity == false
      && defaultJson.compositor == "auto"
      && !(defaultJson ? promptCommand);

    unitFollowsGraphicalSession =
      defaultUnit.Install.WantedBy
      == ["graphical-session.target"]
      && defaultUnit.Unit.PartOf == ["graphical-session.target"]
      && defaultUnit.Service.KillMode == "process";

    bothCompositorsHaveNoDesktopCondition = defaultUnit.Unit.ConditionEnvironment == ["WAYLAND_DISPLAY"];

    pinnedCompositorIsConditioned =
      pinnedJson.compositor
      == "hyprland"
      && pinned.systemd.user.services.desktop-session-restore.Unit.ConditionEnvironment
      == ["WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=Hyprland"]
      && pinnedJson.promptOnLogin;

    excludeAppIdsMergeAndDedupe = mergedJson.excludeAppIds == ["waybar" "rofi"] || mergedJson.excludeAppIds == ["rofi" "waybar"];

    firefoxIdentityRegistersExtension =
      pinned.modules.desktop.browsers.session-restore-identity.enable
      && !defaults.modules.desktop.browsers.session-restore-identity.enable;

    disabledRemovesOwnedState =
      !(disabled.systemd.user.services ? desktop-session-restore)
      && !(disabled.xdg.configFile ? "desktop-session-restore/config.json")
      && !disabled.modules.desktop.browsers.session-restore-identity.enable;
  };
}
