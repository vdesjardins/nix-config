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

  extraProjection = cfg: {
    addedAssociations = builtins.sort builtins.lessThan (builtins.attrNames (cfg.xdg.mimeApps.associations.added or {}));
    defaultApplications = builtins.sort builtins.lessThan (builtins.attrNames (cfg.xdg.mimeApps.defaultApplications or {}));
  };

  result = harness.checkModule {
    name = "chromium";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "browsers" "chromium"];
    inherit extraProjection;
  };

  mkMinimal = extra:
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
        }
        extra
      ];
    }).config;

  enabled = mkMinimal {
    modules.desktop.browsers.chromium.enable = true;
  };
  disabled = mkMinimal {
    modules.desktop.browsers.chromium.enable = false;
  };

  vinceV =
    if system == "x86_64-linux"
    then flake.homeConfigurations."vince@v".config
    else null;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions =
    {
      independent = result.ok || throw (builtins.toJSON result);
      enablesUpstreamChromium = enabled.programs.chromium.enable;
      registersAllBrowserMimeTypes =
        lib.all (mime: (enabled.xdg.mimeApps.associations.added.${mime} or []) == ["chromium-browser.desktop"]) browserViewableMimeTypes;
      doesNotSetDefaultApplications = enabled.xdg.mimeApps.defaultApplications == {};
      disabledClearsAssociations = disabled.xdg.mimeApps.associations.added == {};
      disabledDisablesUpstreamChromium = !disabled.programs.chromium.enable;
    }
    // lib.optionalAttrs (vinceV != null) {
      vinceVEnablesChromium = vinceV.modules.desktop.browsers.chromium.enable && vinceV.programs.chromium.enable;
    };

  checks = lib.optionalAttrs (vinceV != null) {
    vince-v-mimeapps = pkgs.runCommand "vince-v-mimeapps-check" {} ''
      mimeapps="${vinceV.xdg.configFile."mimeapps.list".source}"

      added=$(awk '
        /^\[Added Associations\]$/ { in_section = 1; next }
        /^\[/ { in_section = 0 }
        in_section { print }
      ' "$mimeapps")

      defaults=$(awk '
        /^\[Default Applications\]$/ { in_section = 1; next }
        /^\[/ { in_section = 0 }
        in_section { print }
      ' "$mimeapps")

      check_added() {
        local mime="$1"
        local line
        line=$(printf '%s\n' "$added" | grep -F "''${mime}=" || true)
        if [[ -z "$line" ]]; then
          echo "Missing [Added Associations] entry for $mime" >&2
          exit 1
        fi
        for desktop in firefox.desktop chromium-browser.desktop; do
          if ! printf '%s\n' "$line" | grep -qF "$desktop"; then
            echo "Expected $desktop in [Added Associations] for $mime, got: $line" >&2
            exit 1
          fi
        done
      }

      for mime in \
        x-scheme-handler/http \
        x-scheme-handler/https \
        text/html \
        application/xhtml+xml \
        text/plain \
        text/markdown \
        application/json \
        text/csv \
        text/xml \
        application/xml \
        application/pdf \
        image/png \
        image/jpeg \
        audio/mpeg \
        video/mp4; do
        check_added "$mime"
      done

      check_default() {
        local expected="$1"
        if ! grep -qxF "$expected" <<<"$defaults"; then
          echo "Expected [Default Applications] line '$expected' not found" >&2
          printf '%s\n' "$defaults" >&2
          exit 1
        fi
      }

      check_default "application/pdf=anomaly.darkline.desktop;org.pwmt.zathura.desktop"
      check_default "image/png=imv-dir.desktop"
      check_default "image/jpeg=imv-dir.desktop"
      check_default "text/csv=nvim-csv.desktop"
      check_default "inode/directory=thunar.desktop"
      check_default "x-scheme-handler/http=firefox.desktop"
      check_default "x-scheme-handler/https=firefox.desktop"
      check_default "text/html=firefox.desktop"
      check_default "image/svg+xml=firefox.desktop"

      touch "$out"
    '';
  };
}
