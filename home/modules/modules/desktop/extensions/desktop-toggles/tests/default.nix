{
  flake,
  pkgs,
  lib,
  ...
}: let
  base = flake.homeConfigurations."vince@v";

  disabled = base.extendModules {
    modules = [{modules.desktop.extensions.desktop-toggles.enable = lib.mkForce false;}];
  };

  noWaybar = base.extendModules {
    modules = [{modules.desktop.extensions.waybar.enable = lib.mkForce false;}];
  };

  customized = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.desktop-toggles = {
          nightLightTemp = 3500;
          waybarSignal = 12;
          hyprlandGapsIn = 4;
          hyprlandGapsOut = 8;
        };
      }
    ];
  };

  bar = home: home.config.programs.waybar.settings.mainBar or {};
  hasPkg = name: home: lib.any (pkg: lib.getName pkg == name) home.config.home.packages;
  desktopTogglePkg = lib.findFirst (pkg: lib.getName pkg == "desktop-toggle") null base.config.home.packages;

  hasHyprBind = home:
    lib.any
    (b: (b._args or []) != [] && builtins.head b._args == "SUPER + CTRL + O")
    (home.config.wayland.windowManager.hyprland.settings.bind or []);

  hasNiriBind = home:
    (home.config.wayland.windowManager.niri.settings.binds or {}) ? "Mod+Ctrl+O";
in {
  systems = lib.platforms.linux;

  assertions = {
    enabledOnHost = base.config.modules.desktop.extensions.desktop-toggles.enable;
    installsPackages = hasPkg "desktop-toggle" base && hasPkg "wlsunset" base;
    enablesWaybarWidget =
      base.config.modules.desktop.extensions.waybar.toggles.enable
      && builtins.elem "custom/toggles" (bar base).modules-center
      && !(builtins.elem "idle_inhibitor" (bar base).modules-center)
      && (bar base)."custom/toggles".signal == 8
      && (bar base)."custom/toggles".return-type == "json"
      && (bar base)."custom/toggles".menu == "on-click";
    registersQuickshellWidget =
      base.config.modules.desktop.extensions.quickshell.bar.widgets ? desktop-toggles
      && base.config.modules.desktop.extensions.quickshell.bar.widgets.desktop-toggles.enable
      && base.config.modules.desktop.extensions.quickshell.bar.widgets.desktop-toggles.component == "desktop-toggles";
    addsCompositorBinds = hasHyprBind base && hasNiriBind base;
    disablingRemovesEverything =
      !(hasPkg "desktop-toggle" disabled)
      && !(hasPkg "wlsunset" disabled)
      && !disabled.config.modules.desktop.extensions.waybar.toggles.enable
      && !(disabled.config.modules.desktop.extensions.quickshell.bar.widgets ? desktop-toggles)
      && !((bar disabled) ? "custom/toggles")
      && !(builtins.elem "custom/toggles" (bar disabled).modules-center)
      && !(hasHyprBind disabled)
      && !(hasNiriBind disabled);
    waybarRemainsHealthyWhenDisabled = disabled.config.programs.waybar.enable;
    independentOfWaybar =
      !noWaybar.config.programs.waybar.enable
      && !((bar noWaybar) ? "custom/toggles")
      && hasPkg "desktop-toggle" noWaybar;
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
      export DESKTOP_TOGGLES_HYPRCTL="$MOCK_BIN/hyprctl"
      export DESKTOP_TOGGLES_ROFI="$MOCK_BIN/rofi"
      export DESKTOP_TOGGLES_QS="$MOCK_BIN/qs"
      export XDG_CURRENT_DESKTOP="Hyprland"
      unset HYPRLAND_INSTANCE_SIGNATURE NIRI_SOCKET SWAYSOCK || true

      BIN="${lib.getExe desktopTogglePkg}"

      # 1. Initial status and waybar JSON
      [[ "$("$BIN" status)" == $'nightlight=off\ndnd=off\nidle=off\nzen=off' ]]
      wb="$("$BIN" waybar)"
      [[ "$(printf '%s' "$wb" | jq -r '.text')" == "󰔡" ]]
      [[ "$(printf '%s' "$wb" | jq -r '.class')" == "inactive" ]]

      # 2. Night Light toggle
      "$BIN" nightlight toggle
      sleep 0.1
      [[ "$("$BIN" nightlight status)" == "on" ]]
      grep -q "wlsunset -t 4000 -T 4001" "$LOG"
      grep -q "pkill -RTMIN+8 waybar" "$LOG"
      wb="$("$BIN" waybar)"
      [[ "$(printf '%s' "$wb" | jq -r '.class')" == "active" ]]
      [[ "$(printf '%s' "$wb" | jq -r '.tooltip')" == *"Night Light (4000K)"* ]]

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

      # 8. Structured JSON output for Quickshell
      js="$(XDG_CURRENT_DESKTOP="niri" "$BIN" json)"
      printf '%s' "$js" | jq -e '.nightlight == true and .nightLightTemp == 4000 and .dnd == true and .idle == true and .zen == true' >/dev/null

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
