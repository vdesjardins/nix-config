{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  helper = flake.outPath + "/checks/module-independence-eval.nix";
  harness = import helper {inherit flake system;};
  browserMimeTypes = import ../../../../../../../lib/browser-mime-types.nix {inherit lib;};
  inherit (browserMimeTypes) browserViewableMimeTypes;
  inherit (pkgs.stdenv.hostPlatform) isLinux;

  extraProjection = cfg: {
    addedAssociations = builtins.sort builtins.lessThan (builtins.attrNames (cfg.xdg.mimeApps.associations.added or {}));
    defaultApplications = builtins.sort builtins.lessThan (builtins.attrNames (cfg.xdg.mimeApps.defaultApplications or {}));
  };

  result = harness.checkModule {
    name = "firefox";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "browsers" "firefox"];
    inherit extraProjection;
  };

  mkMinimal = modules:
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
              homeDirectory =
                if isLinux
                then "/home/test"
                else "/Users/test";
              stateVersion = "24.11";
            };
          }
        ]
        ++ modules;
    }).config;

  enabled = mkMinimal [
    ../default.nix
    {modules.desktop.browsers.firefox.enable = true;}
  ];

  bothBrowsers = mkMinimal [
    ../default.nix
    ../../chromium/default.nix
    {
      xdg.mimeApps.enable = true;
      modules.desktop.browsers.firefox.enable = true;
      modules.desktop.browsers.chromium.enable = true;
    }
  ];

  onlyFirefox = mkMinimal [
    ../default.nix
    ../../chromium/default.nix
    {
      xdg.mimeApps.enable = true;
      modules.desktop.browsers.firefox.enable = true;
      modules.desktop.browsers.chromium.enable = false;
    }
  ];

  onlyChromium = mkMinimal [
    ../default.nix
    ../../chromium/default.nix
    {
      xdg.mimeApps.enable = true;
      modules.desktop.browsers.firefox.enable = false;
      modules.desktop.browsers.chromium.enable = true;
    }
  ];
in {
  systems = ["x86_64-linux" "aarch64-linux" "aarch64-darwin"];

  assertions =
    {
      independent = result.ok || throw (builtins.toJSON result);
    }
    // lib.optionalAttrs isLinux {
      registersAllBrowserMimeTypes =
        lib.all (mime: (enabled.xdg.mimeApps.associations.added.${mime} or []) == ["firefox.desktop"]) browserViewableMimeTypes;
      preservesDefaultApplications =
        (enabled.xdg.mimeApps.defaultApplications."x-scheme-handler/http" or []) == ["firefox.desktop"]
        && (enabled.xdg.mimeApps.defaultApplications."x-scheme-handler/https" or []) == ["firefox.desktop"]
        && (enabled.xdg.mimeApps.defaultApplications."text/html" or []) == ["firefox.desktop"]
        && (enabled.xdg.mimeApps.defaultApplications."image/svg+xml" or []) == ["firefox.desktop"];
      mergesWithChromiumInAddedAssociations =
        lib.all (
          mime: let
            apps = bothBrowsers.xdg.mimeApps.associations.added.${mime} or [];
          in
            builtins.elem "firefox.desktop" apps && builtins.elem "chromium-browser.desktop" apps
        )
        browserViewableMimeTypes;
      disablingChromiumKeepsOnlyFirefox =
        lib.all (mime: (onlyFirefox.xdg.mimeApps.associations.added.${mime} or []) == ["firefox.desktop"]) browserViewableMimeTypes;
      disablingFirefoxKeepsOnlyChromium =
        lib.all (mime: (onlyChromium.xdg.mimeApps.associations.added.${mime} or []) == ["chromium-browser.desktop"]) browserViewableMimeTypes;
    }
    // lib.optionalAttrs (!isLinux) {
      darwinSkipsMimeApps =
        enabled.xdg.mimeApps.associations.added == {}
        && enabled.xdg.mimeApps.defaultApplications == {};
    };
}
