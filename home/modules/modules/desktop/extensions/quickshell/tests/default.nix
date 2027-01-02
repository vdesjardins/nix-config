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
    explicitDeps = [(flake.outPath + "/home/modules/modules/desktop/window-managers/niri")];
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
          ../../../window-managers/niri/default.nix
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
            office-printer = {
              enable = true;
              section = "right";
              order = 60;
              component = "printer";
              settings.name = "Brother-HL-3170CDW";
            };
            media.settings.ignoredPlayers = ["firefox"];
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

  printerByComponent = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        bar.widgets.office-printer = {
          enable = true;
          section = "right";
          order = 60;
          component = "printer";
          settings.name = "Office";
        };
      };
    }
  ];

  coexisting = evalHome [
    ../../waybar/default.nix
    ../../dunst/default.nix
    ../../rofi/default.nix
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

  aiUsageEnabled = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        bar.widgets.ai-usage.enable = true;
      };
    }
  ];

  withProviders = evalHome [
    ../../desktop-toggles/default.nix
    ../../switchblade/default.nix
    ../../switchblade-picker/default.nix
    ../../../tools/screen-recorder/default.nix
    ../../waybar/default.nix
    ../../../window-managers/hyprland/default.nix
    {
      programs.rofi.enable = true;
      modules.desktop = {
        extensions = {
          quickshell = {
            enable = true;
            bar.widgets.ai-usage.enable = true;
          };
          desktop-toggles.enable = true;
        };
        tools.screen-recorder.enable = true;
      };
    }
  ];

  notifying = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        notifications.enable = true;
      };
    }
  ];
  quiet = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        osd.enable = false;
      };
    }
  ];
  conflicting = evalHome [
    {
      modules.desktop.extensions.quickshell = {
        enable = true;
        notifications.enable = true;
      };
      services.dunst.enable = true;
    }
  ];
  # The desktop role's composition: fallback daemons stay installed, off Niri.
  cutover = evalHome [
    ../../waybar/default.nix
    ../../dunst/default.nix
    ../../../../services/wifi/default.nix
    ../../../window-managers/hyprland/default.nix
    {
      modules = {
        services.wifi.enable = true;
        desktop.extensions = {
          quickshell = {
            enable = true;
            notifications.enable = true;
          };
          waybar = {
            enable = true;
            font = "mononoki Nerd Font";
            skipDesktops = ["niri"];
          };
          dunst = {
            enable = true;
            font = "mononoki Nerd Font 12";
            settings = {};
            skipDesktops = ["niri"];
          };
        };
      };
    }
  ];
  conditions = c: name: lib.toList c.systemd.user.services.${name}.Unit.ConditionEnvironment;
  host = flake.homeConfigurations."vince@v".config;
  hostWidgets = host.modules.desktop.extensions.quickshell.bar.widgets;
  hostWithoutShell =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [{modules.desktop.extensions.quickshell.enable = false;}];
    })
    .config;
  niriBinds = c: c.modules.desktop.window-managers.niri.keybindings;
  notificationKeys = ["Mod+Ctrl+Space" "Mod+Ctrl+Grave" "Mod+Ctrl+N"];

  shellDir = enabled.programs.quickshell.configs.default;
  customShellDir = customized.programs.quickshell.configs.default;
  providersShellDir = withProviders.programs.quickshell.configs.default;
  quickshellDevPkg = lib.findFirst (p: lib.getName p == "quickshell-dev") null enabled.home.packages;
  qsUnit = enabled.systemd.user.services.quickshell;
  qsUnitEnv = qsUnit.Service.Environment or [];
  printerUnitEnv = printerByComponent.systemd.user.services.quickshell.Service.Environment or [];
  aiUsageUnitEnv = aiUsageEnabled.systemd.user.services.quickshell.Service.Environment or [];
in {
  systems = lib.platforms.linux;

  assertions = {
    moduleIndependence = independence.ok;
    offByDefault =
      !off.modules.desktop.extensions.quickshell.enable
      && !off.programs.quickshell.enable;
    wrapsUpstreamProgramsQuickshell =
      enabled.programs.quickshell.enable
      && enabled.programs.quickshell.activeConfig == "default"
      && enabled.programs.quickshell.configs ? default;
    notificationsOffByDefault = !enabled.modules.desktop.extensions.quickshell.notifications.enable;
    notificationKeysOnlyWhenOwning =
      lib.all (k: niriBinds notifying ? ${k}) notificationKeys
      && lib.all (k: !(niriBinds enabled ? ${k})) notificationKeys
      && lib.all (k: !(niriBinds off ? ${k})) notificationKeys;
    # Home Manager throws from `.config` when an assertion fails.
    dunstConflictRejected =
      !(builtins.tryEval (builtins.seq conflicting.home.username true)).success;
    osdCanBeDisabled =
      !(lib.any (lib.hasPrefix "QUICKSHELL_UDEVADM_BIN=") quiet.systemd.user.services.quickshell.Service.Environment)
      && lib.any (lib.hasPrefix "QUICKSHELL_UDEVADM_BIN=") qsUnitEnv;
    printerOffByDefault =
      !enabled.modules.desktop.extensions.quickshell.bar.widgets.printer.enable
      && !(lib.any (lib.hasPrefix "QUICKSHELL_PRINTER_STATUS_CMD=") qsUnitEnv)
      && !(lib.any (lib.hasPrefix "QUICKSHELL_CUPS_OPEN_CMD=") qsUnitEnv);
    printerWiredByComponentName =
      lib.any (lib.hasPrefix "QUICKSHELL_PRINTER_STATUS_CMD=") printerUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_CUPS_OPEN_CMD=") printerUnitEnv;
    aiUsageOffByDefault =
      !enabled.modules.desktop.extensions.quickshell.bar.widgets.ai-usage.enable
      && !(lib.any (lib.hasPrefix "QUICKSHELL_AI_USAGE_CMD=") qsUnitEnv)
      && !(lib.any (lib.hasPrefix "QUICKSHELL_AI_USAGE_TUI_CMD=") qsUnitEnv);
    aiUsageWiredWhenEnabled =
      lib.any (lib.hasPrefix "QUICKSHELL_AI_USAGE_CMD=") aiUsageUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_AI_USAGE_TUI_CMD=") aiUsageUnitEnv;
    # Single store-path values ensure systemd never word-splits launcher commands.
    systemdEnvHasNoWhitespace =
      lib.all (entry: builtins.match "[^[:space:]]+" entry != null) qsUnitEnv
      && lib.all (entry: builtins.match "[^[:space:]]+" entry != null) printerUnitEnv
      && lib.all (entry: builtins.match "[^[:space:]]+" entry != null) aiUsageUnitEnv;
    niriOnlySystemdCondition =
      (qsUnit.Unit.ConditionEnvironment or "") == "XDG_CURRENT_DESKTOP=niri"
      && lib.any (lib.hasPrefix "QUICKSHELL_MANIFEST_PATH=") qsUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_THEME_PATH=") qsUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_SYSTEM_STATS_CMD=") qsUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_BRIGHTNESSCTL_BIN=") qsUnitEnv
      && lib.any (lib.hasPrefix "QUICKSHELL_BUSCTL_BIN=") qsUnitEnv;
    restartsOnConfigChange =
      qsUnit.Unit.X-Restart-Triggers
      == ["${shellDir}"]
      && customized.programs.quickshell.configs.default.outPath != shellDir.outPath;
    systemdCanBeDisabled = !(customized.systemd.user.services ? quickshell);
    installsDevHelper = quickshellDevPkg != null;
    coexistsWithWaybarDunstRofi =
      coexisting.programs.quickshell.enable
      && coexisting.programs.waybar.enable
      && coexisting.services.dunst.enable
      && coexisting.programs.rofi.enable
      && !coexisting.modules.desktop.extensions.quickshell.notifications.enable;
    fallbackDaemonsSkipNiri =
      lib.elem "!XDG_CURRENT_DESKTOP=niri" (conditions cutover "dunst")
      && conditions cutover "waybar" == ["WAYLAND_DISPLAY" "!XDG_CURRENT_DESKTOP=niri"];
    fallbackDaemonsKeepHyprland =
      cutover.services.dunst.enable
      && cutover.programs.waybar.enable
      && cutover.modules.desktop.window-managers.hyprland.keybindings ? "SUPER + CTRL + space";
    shellOwnsNiriNotificationKeys =
      lib.all (k: cutover.modules.desktop.window-managers.niri.keybindings ? ${k}) notificationKeys
      && (cutover.modules.desktop.window-managers.niri.keybindings."Mod+Ctrl+Space".action.spawn
        == (niriBinds notifying)."Mod+Ctrl+Space".action.spawn);
    wifiRegistersNetworkCommand =
      lib.hasSuffix "/bin/iwgtk" cutover.modules.desktop.extensions.quickshell.bar.widgets.network.settings.manageCommand;
    hostRunsShell =
      host.modules.desktop.extensions.quickshell.enable
      && host.modules.desktop.extensions.quickshell.notifications.enable
      && lib.elem "!XDG_CURRENT_DESKTOP=niri" (conditions host "dunst")
      && lib.elem "!XDG_CURRENT_DESKTOP=niri" (conditions host "waybar")
      && hostWidgets.ai-usage.enable
      && hostWidgets.printer.enable;
    # Turning the shell off must hand Niri back to Waybar and Dunst.
    hostRollsBack =
      !(lib.elem "!XDG_CURRENT_DESKTOP=niri" (conditions hostWithoutShell "waybar"))
      && !(hostWithoutShell.systemd.user.services.dunst.Unit ? ConditionEnvironment)
      && lib.hasSuffix "dunstctl" (lib.head hostWithoutShell.modules.desktop.window-managers.niri.keybindings."Mod+Ctrl+Space".action.spawn);
  };

  checks = {
    manifest-and-theme =
      pkgs.runCommand "quickshell-manifest-and-theme" {
        nativeBuildInputs = [pkgs.jq];
      } ''
        set -euo pipefail

        # Default manifest
        jq -e '.bar.position == "bottom" and .bar.style == "island" and .bar.exclusiveZone == true' ${shellDir}/manifest.json >/dev/null
        jq -e '.notifications.enable == false and .osd.enable == true' ${shellDir}/manifest.json >/dev/null
        jq -e '.osd.enable == false' ${quiet.programs.quickshell.configs.default}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "notifications") | .section == "right"' ${notifying.programs.quickshell.configs.default}/manifest.json >/dev/null
        jq -e '([.widgets[] | select(.section == "left") | .id]) == ["workspaces", "active-window"]' ${shellDir}/manifest.json >/dev/null
        jq -e '([.widgets[] | select(.section == "center") | .id]) == ["system-monitors", "tray", "gamemode"]' ${shellDir}/manifest.json >/dev/null
        jq -e '([.widgets[] | select(.section == "right") | .id]) == ["media", "audio", "backlight", "network", "battery", "clock"]' ${shellDir}/manifest.json >/dev/null

        # Default theme
        jq -e '.name == "tokyo-night" and .fontFamily == "mononoki Nerd Font"' ${shellDir}/theme.json >/dev/null
        jq -e '.colors.surface == "#24283b" and .colors.accent == "#7aa2f7"' ${shellDir}/theme.json >/dev/null
        jq -e '.overrideFile | endswith("/quickshell-shell/theme.json")' ${shellDir}/theme.json >/dev/null

        # Custom manifest: active-window disabled, office-printer enabled, ignoredPlayers set, custom-badge registered
        jq -e '.bar.position == "top" and .bar.style == "glassy" and .bar.exclusiveZone == false' ${customShellDir}/manifest.json >/dev/null
        jq -e '(.widgets | map(.id) | index("active-window")) == null' ${customShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "office-printer") | .component == "printer" and .section == "right" and .settings.name == "Brother-HL-3170CDW"' ${customShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "media") | .settings.ignoredPlayers == ["firefox"]' ${customShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "custom-badge") | .section == "center" and .settings.label == "demo" and (.component | endswith("CustomBadge.qml"))' ${customShellDir}/manifest.json >/dev/null
        jq -e '.name == "tokyo-night-storm"' ${customShellDir}/theme.json >/dev/null

        # Provider-registered widgets (desktop-toggles, recording) + opt-in ai-usage
        jq -e '.widgets[] | select(.id == "desktop-toggles") | .section == "center" and .component == "desktop-toggles" and (.settings.command | endswith("/bin/desktop-toggle"))' ${providersShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "recording") | .section == "center" and .component == "recording" and (.settings.command | endswith("/bin/screen-record-toggle"))' ${providersShellDir}/manifest.json >/dev/null
        jq -e '.widgets[] | select(.id == "ai-usage") | .section == "right" and .component == "ai-usage" and .settings.intervalSeconds == 300' ${providersShellDir}/manifest.json >/dev/null

        touch "$out"
      '';

    qml-lint = let
      lint = lib.getExe (import (flake.outPath + "/checks/qml-lint.nix") {inherit pkgs;});
    in
      pkgs.runCommand "quickshell-qml-lint" {} ''
        set -euo pipefail
        ${lint} ${shellDir}

        # Negative fixture: verify qmllint actually fails on an unknown property.
        cat > "$TMPDIR/Broken.qml" <<'EOF'
        import QtQuick
        Item {
            nonExistentPropertyForTest: 42
        }
        EOF
        if ${lint} ${shellDir} "$TMPDIR/Broken.qml" >/dev/null 2>&1; then
          echo "expected qmllint to fail on Broken.qml" >&2
          exit 1
        fi

        touch "$out"
      '';

    scripts-tests =
      pkgs.runCommand "quickshell-scripts-tests" {
        nativeBuildInputs = [pkgs.python3];
      } ''
        set -euo pipefail
        export PYTHONDONTWRITEBYTECODE=1
        export QUICKSHELL_SCRIPTS_DIR=${../scripts}
        python3 -m unittest discover -s ${./.} -p 'test_*.py' -v
        touch "$out"
      '';

    startup-smoke =
      pkgs.runCommand "quickshell-startup-smoke" {
        nativeBuildInputs = [
          pkgs.quickshell
          pkgs.xvfb-run
          pkgs.jq
        ];
      } ''
        set -euo pipefail
        mkdir -p "$TMPDIR/run" "$TMPDIR/cache" "$TMPDIR/state"

        run_case() {
          local label="$1"
          local manifest_override="$2"
          local expected_count="$3"
          local required_widget="$4"

          local case_run="$TMPDIR/run/$label"
          mkdir -p "$case_run"
          local log_file="$TMPDIR/$label.log"
          local status_file="$TMPDIR/$label.status.json"

          xvfb-run -a bash -c '
            set -euo pipefail
            export LC_ALL=C.UTF-8
            export XDG_RUNTIME_DIR="'"$case_run"'"
            export XDG_CACHE_HOME="'"$TMPDIR/cache"'"
            export XDG_STATE_HOME="'"$TMPDIR/state"'"
            export QT_QPA_PLATFORM=xcb
            export QT_QPA_PLATFORMTHEME=""
            export QSG_RHI_BACKEND=software
            export QUICKSHELL_THEME_PATH="'"${shellDir}/theme.json"'"
            if [ -n "'"$manifest_override"'" ]; then
              export QUICKSHELL_MANIFEST_PATH="'"$manifest_override"'"
            else
              export QUICKSHELL_MANIFEST_PATH="'"${shellDir}/manifest.json"'"
            fi

            quickshell -n -p "'"${shellDir}"'" >"'"$log_file"'" 2>&1 &
            qs_pid=$!
            trap "kill $qs_pid 2>/dev/null || true; wait $qs_pid 2>/dev/null || true" EXIT

            for _ in $(seq 1 60); do
              if grep -qE "Configuration Loaded|Failed to load configuration" "'"$log_file"'" 2>/dev/null; then
                break
              fi
              sleep 0.1
            done

            if ! grep -q "Configuration Loaded" "'"$log_file"'"; then
              cat "'"$log_file"'" >&2
              exit 1
            fi

            sleep 0.3
            if ! quickshell ipc --pid "$qs_pid" call shell status 2>"'"$status_file.err"'" | grep -E "^\\{" | tail -n 1 >"'"$status_file"'"; then
              cat "'"$log_file"'" >&2
              cat "'"$status_file.err"'" >&2
              exit 1
            fi
          '

          if ! jq -e ".theme == \"tokyo-night\" and .widgetCount == $expected_count" "$status_file" >/dev/null; then
            echo "=== status ($label) ===" >&2
            cat "$status_file" >&2
            echo "=== log ($label) ===" >&2
            cat "$log_file" >&2
            exit 1
          fi
          jq -e --arg w "$required_widget" '.visibleWidgets | any(endswith(":" + $w))' "$status_file" >/dev/null
        }

        # Default manifest: loads cleanly and always-on widgets (clock, system-monitors, audio, network) are visible.
        run_case "default" "" 11 "clock"
        jq -e '.visibleWidgets | any(endswith(":system-monitors"))' "$TMPDIR/default.status.json" >/dev/null
        jq -e '.visibleWidgets | any(endswith(":audio"))' "$TMPDIR/default.status.json" >/dev/null
        jq -e '.visibleWidgets | any(endswith(":network"))' "$TMPDIR/default.status.json" >/dev/null

        # Clock-only manifest: only 1 widget is registered and visible.
        cat > "$TMPDIR/clock-only.json" <<'EOF'
        {
          "version": 1,
          "notifications": { "enable": false },
          "bar": { "position": "bottom", "style": "island", "height": 52, "exclusiveZone": true },
          "widgets": [
            { "id": "clock", "section": "right", "order": 90, "component": "clock", "settings": { "showSeconds": true, "showUtc": true } }
          ]
        }
        EOF
        run_case "clock-only" "$TMPDIR/clock-only.json" 1 "clock"

        # Verify disabled widgets did not initialize MPRIS, PipeWire, SNI, UPower, or NetworkManager.
        if grep -qE "quickshell\.service\.(mpris|pipewire|sni|upower|powerprofiles)|quickshell\.network" "$TMPDIR/clock-only.log"; then
          echo "unexpected backend initialization in clock-only manifest:" >&2
          cat "$TMPDIR/clock-only.log" >&2
          exit 1
        fi

        # Dynamic panels manifest: desktop-toggles, recording, ai-usage, clock all load cleanly.
        cat > "$TMPDIR/dynamic-widgets.json" <<'EOF'
        {
          "version": 1,
          "notifications": { "enable": false },
          "bar": { "position": "bottom", "style": "island", "height": 52, "exclusiveZone": true },
          "widgets": [
            { "id": "desktop-toggles", "section": "center", "order": 30, "component": "desktop-toggles", "settings": { "command": "true", "nightLightTemp": 4000 } },
            { "id": "recording", "section": "center", "order": 40, "component": "recording", "settings": { "command": "true" } },
            { "id": "ai-usage", "section": "right", "order": 40, "component": "ai-usage", "settings": { "intervalSeconds": 300 } },
            { "id": "clock", "section": "right", "order": 90, "component": "clock", "settings": { "showSeconds": true, "showUtc": true } }
          ]
        }
        EOF
        run_case "dynamic-widgets" "$TMPDIR/dynamic-widgets.json" 4 "desktop-toggles"
        jq -e '.visibleWidgets | any(endswith(":ai-usage"))' "$TMPDIR/dynamic-widgets.status.json" >/dev/null

        touch "$out"
      '';

    notifications-smoke = let
      notifyingDir = notifying.programs.quickshell.configs.default;
    in
      pkgs.runCommand "quickshell-notifications-smoke" {
        nativeBuildInputs = [
          pkgs.quickshell
          pkgs.sway
          pkgs.dbus
          pkgs.glib
          pkgs.libnotify
          pkgs.systemd
          pkgs.jq
          pkgs.python3
        ];
        FONTCONFIG_FILE = pkgs.makeFontsConf {fontDirectories = [pkgs.dejavu_fonts];};
      } ''
        set -euo pipefail
        export HOME="$TMPDIR" LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$TMPDIR/config"
        export XDG_RUNTIME_DIR="$TMPDIR/run" XDG_CACHE_HOME="$TMPDIR/cache" XDG_STATE_HOME="$TMPDIR/state"
        mkdir -m 700 "$XDG_RUNTIME_DIR"
        timeout 240 dbus-run-session --config-file=${pkgs.dbus}/share/dbus-1/session.conf -- \
          bash ${./notifications.sh} ${notifyingDir} ${./layer_surfaces.py}
        touch "$out"
      '';

    # Quotas reach the rows through a delegate, as Qt lists rather than JS arrays.
    ai-usage-quota-rows =
      pkgs.runCommand "quickshell-ai-usage-quota-rows" {
        nativeBuildInputs = [pkgs.quickshell pkgs.xvfb-run];
      } ''
        set -euo pipefail
        export HOME="$TMPDIR" LC_ALL=C.UTF-8 XDG_RUNTIME_DIR="$TMPDIR/run"
        export XDG_CACHE_HOME="$TMPDIR/cache" XDG_STATE_HOME="$TMPDIR/state"
        export QT_QPA_PLATFORM=xcb QSG_RHI_BACKEND=software
        export QUICKSHELL_THEME_PATH=${shellDir}/theme.json
        export QUICKSHELL_MANIFEST_PATH=${shellDir}/manifest.json
        mkdir -m 700 "$XDG_RUNTIME_DIR"
        cp -rL ${shellDir} shell
        chmod -R u+w shell
        cp ${./quota-rows.qml} shell/quota-rows.qml

        timeout 60 xvfb-run -a quickshell -p "$PWD/shell/quota-rows.qml" >log 2>&1 || true
        grep -q "quota rows: 2,1,0" log || { cat log >&2; exit 1; }
        touch "$out"
      '';

    bell-click =
      pkgs.runCommand "quickshell-bell-click" {
        nativeBuildInputs = [pkgs.quickshell pkgs.sway-unwrapped pkgs.niri pkgs.dbus pkgs.glib pkgs.systemd pkgs.jq pkgs.python3 pkgs.libnotify pkgs.wtype pkgs.foot];
        # The click target is the bell glyph, so the bar's own font is needed.
        FONTCONFIG_FILE = pkgs.makeFontsConf {fontDirectories = [pkgs.nerd-fonts.mononoki];};
        __EGL_VENDOR_LIBRARY_FILENAMES = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";
        LIBGL_DRIVERS_PATH = "${pkgs.mesa}/lib/dri";
        GBM_BACKENDS_PATH = "${pkgs.mesa}/lib/gbm";
      } ''
        set -euo pipefail
        export HOME="$TMPDIR" LC_ALL=C.UTF-8
        timeout 120 bash ${./bell-click.sh} ${notifying.programs.quickshell.configs.default} ${./virtual_pointer.py}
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
