{
  flake,
  pkgs,
  lib,
  system,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};

  dconfFileChooserMode = cfg:
    lib.optional (
      (cfg.dconf.settings ? "org/gtk/settings/file-chooser")
      && (cfg.dconf.settings."org/gtk/settings/file-chooser" ? location-mode)
    )
    cfg.dconf.settings."org/gtk/settings/file-chooser".location-mode;

  independence = harness.checkModule {
    name = "dconf";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "extensions" "dconf"];
    extraProjection = cfg: {
      dconfFileChooserMode = dconfFileChooserMode cfg;
    };
  };

  evaluate = options:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs lib;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        ../default.nix
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.dconf = options;
        }
      ];
    }).config;

  enabled = evaluate {enable = true;};
  overridden = evaluate {
    enable = true;
    fileChooserLocationMode = "path-bar";
  };
  disabled = evaluate {enable = false;};

  hostCfg = flake.homeConfigurations."vince@v".config;
in {
  systems = lib.platforms.linux;

  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);

    enabledSetsFilenameEntry =
      enabled.dconf.enable
      && enabled.dconf.settings."org/gtk/settings/file-chooser".location-mode == "filename-entry";

    locationModeCanBeOverridden =
      overridden.dconf.settings."org/gtk/settings/file-chooser".location-mode == "path-bar";

    disabledOmitsFileChooserSetting =
      !(disabled.dconf.settings ? "org/gtk/settings/file-chooser");

    enabledOnHost =
      hostCfg.modules.desktop.extensions.dconf.enable
      && hostCfg.dconf.enable
      && hostCfg.dconf.settings."org/gtk/settings/file-chooser".location-mode == "filename-entry";
  };

  checks.dconfIniContainsLocationMode = pkgs.runCommand "dconf-file-chooser-ini-check" {} ''
    activation_script=${pkgs.writeText "dconf-activation.sh" hostCfg.home.activation.dconfSettings.data}
    ini_file=$(sed -n 's/.*dconf load \/ < \(\/nix\/store\/[^ ]*\).*/\1/p' "$activation_script" | head -n 1)
    test -n "$ini_file"
    test -f "$ini_file"
    grep -Fxq "[org/gtk/settings/file-chooser]" "$ini_file"
    grep -Fxq "location-mode='filename-entry'" "$ini_file"
    touch "$out"
  '';
}
