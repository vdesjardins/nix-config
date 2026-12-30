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

  independence = harness.checkModule {
    name = "quickshell";
    module = modulePath;
    optionPath = ["modules" "desktop" "extensions" "quickshell"];
    explicitDeps = [];
  };

  evalHome = extraModules:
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
              username = "quickshell-test";
              homeDirectory = "/home/quickshell-test";
              stateVersion = "24.11";
            };
          }
          modulePath
        ]
        ++ extraModules;
    })
    .config;

  off = evalHome [];
  enabled = evalHome [{modules.desktop.extensions.quickshell.enable = true;}];
  customWidgetFile = pkgs.writeText "CustomBadge.qml" "import QtQuick\nItem {}\n";
  customized = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        systemd.enable = false;
        bar = {
          position = "top";
          style = "glassy";
          exclusiveZone = false;
          widgets = {
            active-window.enable = false;
            custom-badge = {
              section = "center";
              order = 15;
              component = customWidgetFile;
              settings.label = "demo";
            };
          };
        };
        theme.name = "tokyo-night-storm";
      };
    }
  ];

  coexisting = evalHome [
    ../../waybar/default.nix
    ../../dunst/default.nix
    ../../rofi/default.nix
    ../../../window-managers/niri/default.nix
    ../../../window-managers/hyprland/default.nix
    {
      modules.desktop.extensions = {
        quickshell.enable = true;
        waybar = {
          enable = true;
          font = "mononoki Nerd Font";
        };
        dunst = {
          enable = true;
          font = "mononoki Nerd Font 12";
          settings = {};
        };
        rofi = {
          enable = true;
          font = "mononoki Nerd Font 12";
        };
      };
    }
  ];

  shellDir = enabled.programs.quickshell.configs.shell;
  customShellDir = customized.programs.quickshell.configs.shell;
  quickshellDevPkg = lib.findFirst (p: lib.getName p == "quickshell-dev") null enabled.home.packages;
  qsUnit = enabled.systemd.user.services.quickshell;
  qsUnitEnv = qsUnit.Service.Environment or [];
in {
  systems = lib.platforms.linux;

  assertions = {
    moduleIndependence = independence.ok;
    offByDefault =
      !off.modules.desktop.extensions.quickshell.enable
      && !off.programs.quickshell.enable;
    wrapsUpstreamProgramsQuickshell =
      enabled.programs.quickshell.enable
      && enabled.programs.quickshell.activeConfig == "shell"
      && enabled.programs.quickshell.configs ? shell;
    notificationsOffByDefault = !enabled.modules.desktop.extensions.quickshell.notifications.enable;
    niriOnlySystemdCondition =
      (qsUnit.Unit.ConditionEnvironment or "") == "XDG_CURRENT_DESKTOP=niri"
      && lib.any (lib.hasPrefix "QUICKSHELL_MANIFEST_PATH=") qsUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_THEME_PATH=") qsUnitEnv;
    systemdCanBeDisabled = !(customized.systemd.user.services ? quickshell);
    installsDevHelper = quickshellDevPkg != null;
    coexistsWithWaybarDunstRofi =
      coexisting.programs.quickshell.enable
      && coexisting.programs.waybar.enable
      && coexisting.services.dunst.enable
      && coexisting.programs.rofi.enable
      && !coexisting.modules.desktop.extensions.quickshell.notifications.enable;
    notEnabledByDefaultOnHost = !flake.homeConfigurations."vince@v".config.modules.desktop.extensions.quickshell.enable;
  };

  checks = {
    manifest-and-theme =
      pkgs.runCommand "quickshell-manifest-and-theme" {
        nativeBuildInputs = [pkgs.jq];
      } ''
        set -euo pipefail

        # Default manifest
        jq -e '.bar.position == "bottom" and .bar.style == "island" and .bar.exclusiveZone == true' ${shellDir}/manifest.json >/dev/null
        jq -e '.notifications.enable == false' ${shellDir}/manifest.json >/dev/null
        jq -e '([.widgets[] | select(.section == "left") | .id]) == ["workspaces", "active-window"]' ${shellDir}/manifest.json >/dev/null
        jq -e '([.widgets[] | select(.section == "right") | .id]) == ["media", "audio", "clock"]' ${shellDir}/manifest.json >/dev/null

        # Default theme
        jq -e '.name == "tokyo-night" and .fontFamily == "mononoki Nerd Font"' ${shellDir}/theme.json >/dev/null
        jq -e '.colors.surface == "#24283b" and .colors.accent == "#7aa2f7"' ${shellDir}/theme.json >/dev/null
        jq -e '.overrideFile | endswith("/quickshell-shell/theme.json")' ${shellDir}/theme.json >/dev/null

        # Custom manifest: active-window disabled, custom-badge registered with Nix-store path
        jq -e '.bar.position == "top" and .bar.style == "glassy" and .bar.exclusiveZone == false' ${customShellDir}/manifest.json >/dev/null
        jq -e '(.widgets | map(.id) | index("active-window")) == null' ${customShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "custom-badge") | .section == "center" and .settings.label == "demo" and (.component | endswith("CustomBadge.qml"))' ${customShellDir}/manifest.json >/dev/null
        jq -e '.name == "tokyo-night-storm"' ${customShellDir}/theme.json >/dev/null

        touch "$out"
      '';

    qml-lint =
      pkgs.runCommand "quickshell-qml-lint" {
        nativeBuildInputs = [pkgs.qt6.qtdeclarative];
      } ''
        set -euo pipefail
        mapfile -t qml_files < <(find ${shellDir} -name '*.qml' | sort)
        test "''${#qml_files[@]}" -gt 0
        qmllint \
          -I ${pkgs.quickshell}/lib/qt-6/qml \
          -I ${shellDir} \
          -I ${shellDir}/services \
          --bare \
          "''${qml_files[@]}"
        touch "$out"
      '';

    dev-script =
      pkgs.runCommand "quickshell-dev-script" {
        nativeBuildInputs = [pkgs.jq];
      } ''
        set -euo pipefail
        dev_bin="${lib.getExe quickshellDevPkg}"

        out_default="$("$dev_bin" --source ${shellDir} --dry-run)"
        grep -qF "QUICKSHELL_DEV_POSITION=top" <<<"$out_default"
        grep -qF "CMD=${lib.getExe pkgs.quickshell} -p ${shellDir}" <<<"$out_default"

        out_custom="$("$dev_bin" --source ${shellDir} --position bottom --style glassy --no-exclusive --dry-run)"
        grep -qF "QUICKSHELL_DEV_POSITION=bottom" <<<"$out_custom"
        grep -qF "QUICKSHELL_DEV_STYLE=glassy" <<<"$out_custom"
        grep -qF "QUICKSHELL_DEV_NO_EXCLUSIVE=1" <<<"$out_custom"

        if "$dev_bin" --position invalid --dry-run >/dev/null 2>&1; then
          echo "expected invalid --position to fail" >&2
          exit 1
        fi

        touch "$out"
      '';
  };
}
