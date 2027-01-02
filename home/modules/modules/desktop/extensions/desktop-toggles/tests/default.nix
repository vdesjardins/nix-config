{
  flake,
  system,
  pkgs,
  lib,
  ...
}: let
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  module = ../default.nix;
  waybar = ../../waybar;
  quickshell = ../../quickshell;
  switchblade = ../../switchblade;
  switchbladePicker = ../../switchblade-picker;
  niri = ../../../window-managers/niri;
  hyprland = ../../../window-managers/hyprland;
  switchbladePkg = flake.packages.${system}.switchblade;

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/desktop-toggles";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "desktop-toggles"];
      explicitDeps = [waybar quickshell switchblade switchbladePicker niri hyprland];
    };

  evaluate = {
    toggles ? {enable = true;},
    waybarEnable ? true,
    quickshellEnable ? true,
    pickerEnable ? true,
  }:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        waybar
        quickshell
        switchblade
        switchbladePicker
        niri
        hyprland
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop = {
            extensions = {
              desktop-toggles = toggles;
              waybar.enable = waybarEnable;
              quickshell.enable = quickshellEnable;
              switchblade-picker.enable = pickerEnable;
            };
            window-managers = {
              niri = {
                enable = true;
                wallpapersPath = "/home/test/Pictures/Wallpapers";
              };
              hyprland = {
                enable = true;
                wallpapersPath = "/home/test/Pictures/Wallpapers";
              };
            };
          };
        }
      ];
    }).config;

  base = flake.homeConfigurations."vince@v".config;
  enabled = evaluate {};
  disabled = evaluate {toggles.enable = false;};
  noWaybar = evaluate {waybarEnable = false;};
  noPicker = evaluate {pickerEnable = false;};
  nullPickerKeybinding = evaluate {
    toggles = {
      enable = true;
      pickerKeybinding = null;
    };
  };
  customized = evaluate {
    toggles = {
      enable = true;
      nightLightTemp = 3500;
      waybarSignal = 12;
      hyprlandGapsIn = 4;
      hyprlandGapsOut = 8;
    };
  };

  bar = cfg: cfg.programs.waybar.settings.mainBar or {};
  pickers = cfg: cfg.modules.desktop.extensions.switchblade-picker.pickers;
  niriBinds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  hasPkg = name: cfg: lib.any (pkg: lib.getName pkg == name) cfg.home.packages;
  desktopTogglePkg = lib.findFirst (pkg: lib.getName pkg == "desktop-toggle") null base.home.packages;

  hasHyprBind = cfg:
    lib.any
    (b: (b._args or []) != [] && builtins.head b._args == "SUPER + CTRL + O")
    (cfg.wayland.windowManager.hyprland.settings.bind or []);

  hasNiriBind = key: cfg:
    (cfg.wayland.windowManager.niri.settings.binds or {}) ? ${key};
in {
  systems = lib.platforms.linux;

  assertions = {
    independent = independence.ok;

    enabledOnHost = base.modules.desktop.extensions.desktop-toggles.enable;
    installsPackages = hasPkg "desktop-toggle" base && hasPkg "wlsunset" base;
    enablesWaybarWidget =
      base.modules.desktop.extensions.waybar.toggles.enable
      && builtins.elem "custom/toggles" (bar base).modules-center
      && !(builtins.elem "idle_inhibitor" (bar base).modules-center)
      && (bar base)."custom/toggles".signal == 8
      && (bar base)."custom/toggles".return-type == "json"
      && (bar base)."custom/toggles".menu == "on-click";
    registersQuickshellWidget =
      base.modules.desktop.extensions.quickshell.bar.widgets ? desktop-toggles
      && base.modules.desktop.extensions.quickshell.bar.widgets.desktop-toggles.enable
      && base.modules.desktop.extensions.quickshell.bar.widgets.desktop-toggles.component == "desktop-toggles";
    registersSwitchbladePickerOnHost =
      base.modules.desktop.extensions.switchblade-picker.enable
      && (pickers base) ? desktop-toggles
      && (pickers base).desktop-toggles.listCommand == [(lib.getExe desktopTogglePkg) "picker"]
      && (pickers base).desktop-toggles.runCommand == [(lib.getExe desktopTogglePkg) "{id}" "toggle"]
      && base.wayland.windowManager.niri.settings.binds."Mod+Alt+O".spawn
      == [(lib.getExe switchbladePkg) "run" "ext:picker/desktop-toggles" "--reveal"]
      && base.wayland.windowManager.niri.settings.binds."Mod+Ctrl+O".spawn
      == [(lib.getExe desktopTogglePkg) "menu"];
    addsCompositorBinds = hasHyprBind base && hasNiriBind "Mod+Ctrl+O" base && hasNiriBind "Mod+Alt+O" base;

    disablingRemovesEverything =
      !(hasPkg "desktop-toggle" disabled)
      && !(hasPkg "wlsunset" disabled)
      && !disabled.modules.desktop.extensions.waybar.toggles.enable
      && !(disabled.modules.desktop.extensions.quickshell.bar.widgets ? desktop-toggles)
      && !((pickers disabled) ? desktop-toggles)
      && !((bar disabled) ? "custom/toggles")
      && !(builtins.elem "custom/toggles" (bar disabled).modules-center)
      && !(hasHyprBind disabled)
      && !(hasNiriBind "Mod+Ctrl+O" disabled)
      && !(hasNiriBind "Mod+Alt+O" disabled);
    waybarRemainsHealthyWhenDisabled = disabled.programs.waybar.enable;
    independentOfWaybar =
      !noWaybar.programs.waybar.enable
      && !((bar noWaybar) ? "custom/toggles")
      && hasPkg "desktop-toggle" noWaybar;
    independentOfSwitchbladePicker =
      (pickers noPicker) ? desktop-toggles
      && !((niriBinds noPicker) ? "Mod+Alt+O")
      && !(noPicker.systemd.user.sockets ? switchblade-picker)
      && !(noPicker.systemd.user.services ? switchblade-picker)
      && hasNiriBind "Mod+Ctrl+O" noPicker
      && hasPkg "desktop-toggle" noPicker;
    nullPickerKeybindingOmitsNiriBind =
      (pickers nullPickerKeybinding) ? desktop-toggles
      && !((niriBinds nullPickerKeybinding) ? "Mod+Alt+O")
      && hasNiriBind "Mod+Ctrl+O" nullPickerKeybinding;
    enabledRegistersPicker =
      (pickers enabled) ? desktop-toggles
      && (niriBinds enabled)."Mod+Alt+O".action.spawn
      == [(lib.getExe switchbladePkg) "run" "ext:picker/desktop-toggles" "--reveal"];
    customSignalPropagates = (bar customized)."custom/toggles".signal == 12;
  };

  checks.cli =
    pkgs.runCommand "desktop-toggle-cli-test" {
      nativeBuildInputs = [pkgs.jq];
    } ''
      set -euo pipefail

      TMP="$(mktemp -d)"
      MOCK_BIN="$TMP/bin"
      STATE="$TMP/state"
      LOG="$TMP/calls.log"
      mkdir -p "$MOCK_BIN" "$STATE"
      touch "$LOG"

      # Mock state files
      printf 'false\n' > "$TMP/dunst_paused"
      printf 'active\n' > "$TMP/hypridle.service"
      printf 'active\n' > "$TMP/swayidle.service"

      cat > "$MOCK_BIN/wlsunset" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "wlsunset $*" >> "$MOCK_LOG"
      touch "$MOCK_TMP/wlsunset_running"
      EOF

      cat > "$MOCK_BIN/pgrep" <<'EOF'
      #!${pkgs.runtimeShell}
      if [[ "$*" == *wlsunset* && -f "$MOCK_TMP/wlsunset_running" ]]; then
        exit 0
      fi
      exit 1
      EOF

      cat > "$MOCK_BIN/pkill" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "pkill $*" >> "$MOCK_LOG"
      if [[ "$*" == *wlsunset* ]]; then
        rm -f "$MOCK_TMP/wlsunset_running"
      fi
      exit 0
      EOF

      cat > "$MOCK_BIN/dunstctl" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "dunstctl $*" >> "$MOCK_LOG"
      case "$1" in
        is-paused) cat "$MOCK_TMP/dunst_paused" ;;
        set-paused)
          case "$2" in
            true) printf 'true\n' > "$MOCK_TMP/dunst_paused" ;;
            false) printf 'false\n' > "$MOCK_TMP/dunst_paused" ;;
            toggle)
              if [[ "$(cat "$MOCK_TMP/dunst_paused")" == "true" ]]; then
                printf 'false\n' > "$MOCK_TMP/dunst_paused"
              else
                printf 'true\n' > "$MOCK_TMP/dunst_paused"
              fi
              ;;
          esac
          ;;
      esac
      EOF

      cat > "$MOCK_BIN/systemctl" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "systemctl $*" >> "$MOCK_LOG"
      # Args: --user <cmd> [flags] <unit>
      shift # --user
      cmd="$1"
      shift
      if [[ "$cmd" == "is-active" ]]; then
        shift # --quiet
        unit="$1"
        [[ "$(cat "$MOCK_TMP/$unit")" == "active" ]]
      elif [[ "$cmd" == "stop" ]]; then
        printf 'inactive\n' > "$MOCK_TMP/$1"
      elif [[ "$cmd" == "start" ]]; then
        printf 'active\n' > "$MOCK_TMP/$1"
      fi
      EOF

      cat > "$MOCK_BIN/systemd-run" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "systemd-run $*" >> "$MOCK_LOG"
      while [[ $# -gt 0 && "$1" != "--" ]]; do
        shift
      done
      [[ "''${1:-}" == "--" ]] && shift
      exec "$@"
      EOF

      cat > "$MOCK_BIN/hyprctl" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "hyprctl $*" >> "$MOCK_LOG"
      EOF

      cat > "$MOCK_BIN/rofi" <<'EOF'
      #!${pkgs.runtimeShell}
      cat > "$MOCK_TMP/rofi_input"
      printf '[OFF] Do Not Disturb\n'
      EOF

      cat > "$MOCK_BIN/qs" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "qs $*" >> "$MOCK_LOG"
      EOF

      chmod +x "$MOCK_BIN"/*

      export MOCK_TMP="$TMP"
      export MOCK_LOG="$LOG"
      export DESKTOP_TOGGLES_STATE_DIR="$STATE"
      export DESKTOP_TOGGLES_WLSUNSET="$MOCK_BIN/wlsunset"
      export DESKTOP_TOGGLES_PGREP="$MOCK_BIN/pgrep"
      export DESKTOP_TOGGLES_PKILL="$MOCK_BIN/pkill"
      export DESKTOP_TOGGLES_DUNSTCTL="$MOCK_BIN/dunstctl"
      export DESKTOP_TOGGLES_SYSTEMCTL="$MOCK_BIN/systemctl"
      export DESKTOP_TOGGLES_SYSTEMD_RUN=""
      export DESKTOP_TOGGLES_HYPRCTL="$MOCK_BIN/hyprctl"
      export DESKTOP_TOGGLES_ROFI="$MOCK_BIN/rofi"
      export DESKTOP_TOGGLES_QS="$MOCK_BIN/qs"
      export XDG_CURRENT_DESKTOP="Hyprland"
      unset HYPRLAND_INSTANCE_SIGNATURE NIRI_SOCKET SWAYSOCK || true

      BIN="${lib.getExe desktopTogglePkg}"

      # 1. Initial status, waybar JSON, and Switchblade picker JSON (all off)
      [[ "$("$BIN" status)" == $'nightlight=off\ndnd=off\nidle=off\nzen=off' ]]
      wb="$("$BIN" waybar)"
      [[ "$(printf '%s' "$wb" | jq -r '.text')" == "󰔡" ]]
      [[ "$(printf '%s' "$wb" | jq -r '.class')" == "inactive" ]]

      pk="$("$BIN" picker)"
      printf '%s' "$pk" | jq -e '
        length == 4
        and map(.id) == ["nightlight", "dnd", "idle", "zen"]
        and .[0].title == "Night Light (4000K)"
        and .[1].title == "Do Not Disturb"
        and .[2].title == "Stay Awake"
        and .[3].title == "Zen Mode"
        and all(.[]; .accessory == "OFF" and .action_title == "Turn On" and .tint == "")
      ' >/dev/null

      # 2. Night Light toggle (nohup fallback when systemd-run is disabled)
      "$BIN" nightlight toggle
      sleep 0.1
      [[ "$("$BIN" nightlight status)" == "on" ]]
      grep -q "wlsunset -t 4000 -T 4001" "$LOG"
      grep -q "pkill -RTMIN+8 waybar" "$LOG"
      wb="$("$BIN" waybar)"
      [[ "$(printf '%s' "$wb" | jq -r '.class')" == "active" ]]
      [[ "$(printf '%s' "$wb" | jq -r '.tooltip')" == *"Night Light (4000K)"* ]]

      # 2b. Night Light on uses systemd-run to detach from short-lived callers when available
      "$BIN" nightlight off
      : > "$LOG"
      DESKTOP_TOGGLES_SYSTEMD_RUN="$MOCK_BIN/systemd-run" "$BIN" nightlight on
      [[ "$("$BIN" nightlight status)" == "on" ]]
      grep -q "systemd-run --user --quiet --collect --no-block -- .*wlsunset -t 4000 -T 4001" "$LOG"

      # 3. DND toggle via Rofi menu
      "$BIN" menu
      grep -q "\[ON\] Night Light (4000K)" "$TMP/rofi_input"
      grep -q "\[OFF\] Do Not Disturb" "$TMP/rofi_input"
      [[ "$("$BIN" dnd status)" == "on" ]]

      # 4. Stay Awake on Hyprland -> hypridle.service
      "$BIN" idle toggle
      [[ "$("$BIN" idle status)" == "on" ]]
      grep -q "systemctl --user stop hypridle.service" "$LOG"

      # 5. Stay Awake on Niri -> swayidle.service (even with stale HYPRLAND_INSTANCE_SIGNATURE)
      XDG_CURRENT_DESKTOP="niri" HYPRLAND_INSTANCE_SIGNATURE="stale" "$BIN" idle toggle
      [[ "$(XDG_CURRENT_DESKTOP="niri" HYPRLAND_INSTANCE_SIGNATURE="stale" "$BIN" idle status)" == "on" ]]
      grep -q "systemctl --user stop swayidle.service" "$LOG"

      # 6. Zen Mode on Hyprland -> SIGUSR1 + hyprctl gaps 0 then restore 5/10
      "$BIN" zen toggle
      [[ "$("$BIN" zen status)" == "on" ]]
      grep -q "pkill -SIGUSR1 waybar" "$LOG"
      grep -q "hyprctl --batch keyword general:gaps_in 0 ; keyword general:gaps_out 0" "$LOG"
      "$BIN" zen toggle
      [[ "$("$BIN" zen status)" == "off" ]]
      grep -q "hyprctl --batch keyword general:gaps_in 5 ; keyword general:gaps_out 10" "$LOG"

      # 7. Zen Mode on Niri -> qs ipc + SIGUSR1, no hyprctl call
      : > "$LOG"
      XDG_CURRENT_DESKTOP="niri" "$BIN" zen toggle
      grep -q "qs ipc call shell setZen true" "$LOG"
      grep -q "qs ipc call widgets refresh desktop-toggles" "$LOG"
      grep -q "pkill -SIGUSR1 waybar" "$LOG"
      if grep -q "hyprctl" "$LOG"; then
        echo "hyprctl should not be called on Niri" >&2
        exit 1
      fi

      # 8. Structured JSON output for Quickshell and live Switchblade picker output (all on)
      js="$(XDG_CURRENT_DESKTOP="niri" "$BIN" json)"
      printf '%s' "$js" | jq -e '.nightlight == true and .nightLightTemp == 4000 and .dnd == true and .idle == true and .zen == true' >/dev/null

      pk_on="$(XDG_CURRENT_DESKTOP="niri" "$BIN" picker)"
      printf '%s' "$pk_on" | jq -e '
        length == 4
        and all(.[]; .accessory == "ON" and .action_title == "Turn Off" and .tint != "")
        and .[1].icon == "bell.slash"
        and .[2].icon == "bolt.fill"
        and .[3].icon == "eye.slash"
      ' >/dev/null

      # Toggling an item via runCommand argv (`<id> toggle`) updates the next picker query live
      XDG_CURRENT_DESKTOP="niri" "$BIN" zen toggle
      pk_after="$(XDG_CURRENT_DESKTOP="niri" "$BIN" picker)"
      printf '%s' "$pk_after" | jq -e '
        (map(select(.id == "zen"))[0] | .accessory == "OFF" and .action_title == "Turn On" and .tint == "" and .icon == "eye")
        and (map(select(.id == "nightlight"))[0] | .accessory == "ON")
      ' >/dev/null

      # Quickshell owns notifications: DND goes over IPC and leaves dunstctl alone.
      cat > "$MOCK_BIN/qs-owner" <<'EOF'
      #!${pkgs.runtimeShell}
      echo "qs $*" >> "$MOCK_LOG"
      [[ "$1 $2 $3 $4" == "ipc call notifications dnd" ]] || exit 0
      case "$5" in
        on) echo on > "$MOCK_TMP/qs_dnd" ;;
        off) echo off > "$MOCK_TMP/qs_dnd" ;;
        toggle)
          if [[ "$(cat "$MOCK_TMP/qs_dnd")" == on ]]; then echo off > "$MOCK_TMP/qs_dnd"; else echo on > "$MOCK_TMP/qs_dnd"; fi
          ;;
      esac
      cat "$MOCK_TMP/qs_dnd"
      EOF
      chmod +x "$MOCK_BIN/qs-owner"
      echo off > "$TMP/qs_dnd"
      export DESKTOP_TOGGLES_QS="$MOCK_BIN/qs-owner"
      export XDG_CURRENT_DESKTOP="niri"
      : > "$LOG"
      "$BIN" dnd toggle
      [[ "$("$BIN" dnd status)" == "on" ]]
      "$BIN" dnd off
      [[ "$("$BIN" dnd status)" == "off" ]]
      grep -q "qs ipc call osd display .* Do Not Disturb On -1" "$LOG"
      ! grep -q "dunstctl" "$LOG" || exit 1

      touch "$out"
    '';
}
