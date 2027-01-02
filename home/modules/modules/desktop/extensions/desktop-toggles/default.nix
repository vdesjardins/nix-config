{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe getExe' mkDefault mkIf mkOption types;
  inherit (lib.options) mkEnableOption;
  inherit (lib.types) int;

  cfg = config.modules.desktop.extensions.desktop-toggles;
  rofiPkg =
    if config.programs.rofi.enable
    then config.programs.rofi.finalPackage
    else pkgs.rofi;

  desktopToggle = pkgs.writeShellApplication {
    name = "desktop-toggle";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.dunst
      pkgs.jq
      pkgs.procps
      pkgs.rofi
      pkgs.systemd
      pkgs.wlsunset
    ];
    text = ''
      set -euo pipefail

      NIGHTLIGHT_TEMP=${toString cfg.nightLightTemp}
      NIGHTLIGHT_HIGH_TEMP=$((NIGHTLIGHT_TEMP + 1))
      WAYBAR_SIGNAL=${toString cfg.waybarSignal}
      HYPRLAND_GAPS_IN=${toString cfg.hyprlandGapsIn}
      HYPRLAND_GAPS_OUT=${toString cfg.hyprlandGapsOut}

      STATE_DIR="''${DESKTOP_TOGGLES_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/desktop-toggles}"
      ZEN_STATE_FILE="$STATE_DIR/zen"

      WLSUNSET_BIN="''${DESKTOP_TOGGLES_WLSUNSET:-${getExe pkgs.wlsunset}}"
      DUNSTCTL_BIN="''${DESKTOP_TOGGLES_DUNSTCTL:-${getExe' pkgs.dunst "dunstctl"}}"
      SYSTEMCTL_BIN="''${DESKTOP_TOGGLES_SYSTEMCTL:-${getExe' pkgs.systemd "systemctl"}}"
      SYSTEMD_RUN_BIN="''${DESKTOP_TOGGLES_SYSTEMD_RUN:-${getExe' pkgs.systemd "systemd-run"}}"
      HYPRCTL_BIN="''${DESKTOP_TOGGLES_HYPRCTL:-${getExe' pkgs.hyprland "hyprctl"}}"
      PKILL_BIN="''${DESKTOP_TOGGLES_PKILL:-${getExe' pkgs.procps "pkill"}}"
      PGREP_BIN="''${DESKTOP_TOGGLES_PGREP:-${getExe' pkgs.procps "pgrep"}}"
      ROFI_BIN="''${DESKTOP_TOGGLES_ROFI:-${getExe rofiPkg}}"
      QS_BIN="''${DESKTOP_TOGGLES_QS:-$(command -v qs 2>/dev/null || true)}"

      qs_call() {
        if [[ -n "$QS_BIN" ]]; then
          "$QS_BIN" ipc call "$@" >/dev/null 2>&1 || true
        fi
      }

      # Prints on/off when Quickshell owns notifications; fails so callers use dunstctl.
      qs_dnd() {
        local state
        is_hyprland && return 1
        [[ -n "$QS_BIN" ]] || return 1
        state="$("$QS_BIN" ipc call notifications dnd "$1" 2>/dev/null)" || return 1
        state="''${state##*$'\n'}"
        [[ "$state" == "on" || "$state" == "off" ]] || return 1
        printf '%s\n' "$state"
      }

      signal_waybar() {
        "$PKILL_BIN" "-RTMIN+''${WAYBAR_SIGNAL}" waybar >/dev/null 2>&1 || true
      }

      signal_bars() {
        if ! is_hyprland; then
          qs_call widgets refresh desktop-toggles
        fi
        signal_waybar
      }

      is_hyprland() {
        case "''${XDG_CURRENT_DESKTOP:-}" in
          *[Hh]yprland*) return 0 ;;
          *[Nn]iri*|*[Ss]way*) return 1 ;;
        esac
        [[ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" && -z "''${NIRI_SOCKET:-}" && -z "''${SWAYSOCK:-}" ]]
      }

      detect_idle_service() {
        if is_hyprland; then
          printf '%s\n' "hypridle.service"
        else
          printf '%s\n' "swayidle.service"
        fi
      }

      nightlight_status() {
        if "$PGREP_BIN" -x wlsunset >/dev/null 2>&1; then
          printf 'on\n'
        else
          printf 'off\n'
        fi
      }

      nightlight_set() {
        case "$1" in
          on)
            if [[ "$(nightlight_status)" != "on" ]]; then
              # Detach into a transient user unit so wlsunset survives short-lived callers like switchblade-picker.service.
              if [[ -n "$SYSTEMD_RUN_BIN" ]] && "$SYSTEMD_RUN_BIN" --user --quiet --collect --no-block -- "$WLSUNSET_BIN" -t "$NIGHTLIGHT_TEMP" -T "$NIGHTLIGHT_HIGH_TEMP" >/dev/null 2>&1; then
                :
              else
                nohup "$WLSUNSET_BIN" -t "$NIGHTLIGHT_TEMP" -T "$NIGHTLIGHT_HIGH_TEMP" </dev/null >/dev/null 2>&1 &
              fi
            fi
            if ! is_hyprland; then
              qs_call osd display "󰖔" "Night Light (''${NIGHTLIGHT_TEMP}K)" -1
            fi
            ;;
          off)
            "$PKILL_BIN" -x wlsunset >/dev/null 2>&1 || true
            if ! is_hyprland; then
              qs_call osd display "󰖔" "Night Light Off" -1
            fi
            ;;
          toggle)
            if [[ "$(nightlight_status)" == "on" ]]; then
              nightlight_set off
            else
              nightlight_set on
            fi
            return 0
            ;;
          status)
            nightlight_status
            return 0
            ;;
          *)
            echo "Usage: desktop-toggle nightlight [on|off|toggle|status]" >&2
            exit 2
            ;;
        esac
        signal_bars
      }

      dnd_status() {
        local paused
        if qs_dnd status; then
          return
        fi
        paused="$("$DUNSTCTL_BIN" is-paused 2>/dev/null || printf 'false')"
        if [[ "$paused" == "true" ]]; then
          printf 'on\n'
        else
          printf 'off\n'
        fi
      }

      dnd_set() {
        local paused
        case "$1" in
          on | off | toggle) ;;
          status)
            dnd_status
            return 0
            ;;
          *)
            echo "Usage: desktop-toggle dnd [on|off|toggle|status]" >&2
            exit 2
            ;;
        esac
        if ! qs_dnd "$1" >/dev/null; then
          case "$1" in
            on) paused=true ;;
            off) paused=false ;;
            toggle) paused=toggle ;;
          esac
          "$DUNSTCTL_BIN" set-paused "$paused"
        fi
        if ! is_hyprland; then
          if [[ "$(dnd_status)" == "on" ]]; then
            qs_call osd display "󰂛" "Do Not Disturb On" -1
          else
            qs_call osd display "󰂚" "Do Not Disturb Off" -1
          fi
        fi
        signal_bars
      }

      idle_status() {
        local unit
        unit="$(detect_idle_service)"
        if "$SYSTEMCTL_BIN" --user is-active --quiet "$unit" >/dev/null 2>&1; then
          printf 'off\n'
        else
          printf 'on\n'
        fi
      }

      idle_set() {
        local unit
        unit="$(detect_idle_service)"
        case "$1" in
          on)
            "$SYSTEMCTL_BIN" --user stop "$unit"
            if ! is_hyprland; then
              qs_call osd display "󰅶" "Stay Awake On" -1
            fi
            ;;
          off)
            "$SYSTEMCTL_BIN" --user start "$unit"
            if ! is_hyprland; then
              qs_call osd display "󰾪" "Stay Awake Off" -1
            fi
            ;;
          toggle)
            if [[ "$(idle_status)" == "on" ]]; then
              idle_set off
            else
              idle_set on
            fi
            return 0
            ;;
          status)
            idle_status
            return 0
            ;;
          *)
            echo "Usage: desktop-toggle idle [on|off|toggle|status]" >&2
            exit 2
            ;;
        esac
        signal_bars
      }

      zen_status() {
        if [[ -f "$ZEN_STATE_FILE" ]]; then
          printf 'on\n'
        else
          printf 'off\n'
        fi
      }

      zen_set() {
        case "$1" in
          on)
            mkdir -p "$STATE_DIR"
            : > "$ZEN_STATE_FILE"
            if ! is_hyprland; then
              qs_call shell setZen true
              qs_call osd display "󰚀" "Zen Mode On" -1
            fi
            "$PKILL_BIN" -SIGUSR1 waybar >/dev/null 2>&1 || true
            if is_hyprland; then
              "$HYPRCTL_BIN" --batch "keyword general:gaps_in 0 ; keyword general:gaps_out 0" >/dev/null 2>&1 || true
            fi
            ;;
          off)
            rm -f "$ZEN_STATE_FILE"
            if ! is_hyprland; then
              qs_call shell setZen false
              qs_call osd display "󰚀" "Zen Mode Off" -1
            fi
            "$PKILL_BIN" -SIGUSR1 waybar >/dev/null 2>&1 || true
            if is_hyprland; then
              "$HYPRCTL_BIN" --batch "keyword general:gaps_in ''${HYPRLAND_GAPS_IN} ; keyword general:gaps_out ''${HYPRLAND_GAPS_OUT}" >/dev/null 2>&1 || true
            fi
            ;;
          toggle)
            if [[ "$(zen_status)" == "on" ]]; then
              zen_set off
            else
              zen_set on
            fi
            return 0
            ;;
          status)
            zen_status
            return 0
            ;;
          *)
            echo "Usage: desktop-toggle zen [on|off|toggle|status]" >&2
            exit 2
            ;;
        esac
        signal_bars
      }

      print_status() {
        printf 'nightlight=%s\n' "$(nightlight_status)"
        printf 'dnd=%s\n' "$(dnd_status)"
        printf 'idle=%s\n' "$(idle_status)"
        printf 'zen=%s\n' "$(zen_status)"
      }

      print_json() {
        local nl dnd idle zen
        nl="$(nightlight_status)"
        dnd="$(dnd_status)"
        idle="$(idle_status)"
        zen="$(zen_status)"
        jq -nc \
          --argjson nightlight "$( [[ "$nl" == "on" ]] && printf true || printf false )" \
          --argjson nightLightTemp "$NIGHTLIGHT_TEMP" \
          --argjson dnd "$( [[ "$dnd" == "on" ]] && printf true || printf false )" \
          --argjson idle "$( [[ "$idle" == "on" ]] && printf true || printf false )" \
          --argjson zen "$( [[ "$zen" == "on" ]] && printf true || printf false )" \
          '{nightlight: $nightlight, nightLightTemp: $nightLightTemp, dnd: $dnd, idle: $idle, zen: $zen}'
      }

      print_waybar() {
        local nl dnd idle
        nl="$(nightlight_status)"
        dnd="$(dnd_status)"
        idle="$(idle_status)"

        local icons=()
        local labels=()

        if [[ "$nl" == "on" ]]; then
          icons+=("󰖔")
          labels+=("Night Light (''${NIGHTLIGHT_TEMP}K)")
        fi
        if [[ "$dnd" == "on" ]]; then
          icons+=("󰂛")
          labels+=("Do Not Disturb")
        fi
        if [[ "$idle" == "on" ]]; then
          icons+=("󰅶")
          labels+=("Stay Awake")
        fi

        if [[ ''${#icons[@]} -eq 0 ]]; then
          jq -nc '{text: "󰔡", tooltip: "Desktop Toggles (all off)\nClick to toggle", class: "inactive"}'
        else
          local text tooltip
          text="$(IFS=' '; printf '%s' "''${icons[*]}")"
          tooltip="$(printf '%s\n' "''${labels[@]}")"$'\n'"Click to toggle"
          jq -nc --arg text "$text" --arg tooltip "$tooltip" '{text: $text, tooltip: $tooltip, class: "active"}'
        fi
      }

      badge() {
        if [[ "$1" == "on" ]]; then
          printf '[ON]'
        else
          printf '[OFF]'
        fi
      }

      run_menu() {
        local nl dnd idle zen choice
        nl="$(nightlight_status)"
        dnd="$(dnd_status)"
        idle="$(idle_status)"
        zen="$(zen_status)"

        choice="$(printf '%s\n' \
          "$(badge "$nl") Night Light (''${NIGHTLIGHT_TEMP}K)" \
          "$(badge "$dnd") Do Not Disturb" \
          "$(badge "$idle") Stay Awake" \
          "$(badge "$zen") Zen Mode" \
          | "$ROFI_BIN" -dmenu -i -p "Desktop Toggles" || true)"

        case "$choice" in
          *"Night Light"*) nightlight_set toggle ;;
          *"Do Not Disturb"*) dnd_set toggle ;;
          *"Stay Awake"*) idle_set toggle ;;
          *"Zen Mode"*) zen_set toggle ;;
          "") exit 0 ;;
        esac
      }

      print_picker() {
        local nl dnd idle zen
        nl="$(nightlight_status)"
        dnd="$(dnd_status)"
        idle="$(idle_status)"
        zen="$(zen_status)"
        jq -nc \
          --arg nl "$nl" \
          --argjson nightLightTemp "$NIGHTLIGHT_TEMP" \
          --arg dnd "$dnd" \
          --arg idle "$idle" \
          --arg zen "$zen" \
          '
          def state_badge(s): if s == "on" then "ON" else "OFF" end;
          def state_action(s): if s == "on" then "Turn Off" else "Turn On" end;
          def state_tint(s; active_tint): if s == "on" then active_tint else "" end;
          [
            {
              id: "nightlight",
              title: "Night Light (\($nightLightTemp)K)",
              subtitle: "Warm display color temperature",
              icon: "moon.fill",
              tint: state_tint($nl; "amber"),
              accessory: state_badge($nl),
              keywords: ["nightlight", "wlsunset", "warm", "temperature", $nl],
              action_title: state_action($nl)
            },
            {
              id: "dnd",
              title: "Do Not Disturb",
              subtitle: "Pause desktop notifications",
              icon: (if $dnd == "on" then "bell.slash" else "bell" end),
              tint: state_tint($dnd; "purple"),
              accessory: state_badge($dnd),
              keywords: ["dnd", "notifications", "quiet", "mute", $dnd],
              action_title: state_action($dnd)
            },
            {
              id: "idle",
              title: "Stay Awake",
              subtitle: "Inhibit idle lock and suspend",
              icon: (if $idle == "on" then "bolt.fill" else "bolt.slash" end),
              tint: state_tint($idle; "green"),
              accessory: state_badge($idle),
              keywords: ["idle", "awake", "caffeine", "inhibit", "swayidle", $idle],
              action_title: state_action($idle)
            },
            {
              id: "zen",
              title: "Zen Mode",
              subtitle: "Hide status bar and distractions",
              icon: (if $zen == "on" then "eye.slash" else "eye" end),
              tint: state_tint($zen; "blue"),
              accessory: state_badge($zen),
              keywords: ["zen", "focus", "bar", "distractions", $zen],
              action_title: state_action($zen)
            }
          ]
          '
      }

      cmd="''${1:-menu}"
      action="''${2:-toggle}"

      case "$cmd" in
        nightlight) nightlight_set "$action" ;;
        dnd) dnd_set "$action" ;;
        idle) idle_set "$action" ;;
        zen) zen_set "$action" ;;
        status) print_status ;;
        json) print_json ;;
        waybar) print_waybar ;;
        picker) print_picker ;;
        menu) run_menu ;;
        *)
          echo "Usage: desktop-toggle <nightlight|dnd|idle|zen|menu|picker|status|json|waybar> [on|off|toggle|status]" >&2
          exit 2
          ;;
      esac
    '';
  };
in {
  options.modules.desktop.extensions.desktop-toggles = {
    enable = mkEnableOption "unified desktop toggles (night light, DND, stay-awake, Zen mode)";

    nightLightTemp = mkOption {
      type = int;
      default = 4000;
      description = "Warm color temperature in Kelvin for wlsunset night light";
    };

    waybarSignal = mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = "RTMIN+N signal number sent to Waybar when toggles change";
    };

    hyprlandGapsIn = mkOption {
      type = int;
      default = 5;
      description = "Default Hyprland general:gaps_in restored when exiting Zen mode";
    };

    hyprlandGapsOut = mkOption {
      type = int;
      default = 10;
      description = "Default Hyprland general:gaps_out restored when exiting Zen mode";
    };

    pickerKeybinding = mkOption {
      type = types.nullOr types.str;
      default = "Mod+Alt+O";
      description = ''
        Niri keybinding chord that launches the Switchblade desktop toggles picker.
        Defaults to `Mod+Alt+O` so `Mod+Ctrl+O` stays on rofi as rollback until
        owner sign-off; set to `null` to omit the keybinding.
      '';
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [
      pkgs.wlsunset
      desktopToggle
    ];

    modules.desktop = {
      extensions = {
        waybar.toggles = {
          enable = mkDefault true;
          command = mkDefault (getExe desktopToggle);
          signal = mkDefault cfg.waybarSignal;
        };

        quickshell.bar.widgets.desktop-toggles = {
          enable = mkDefault true;
          section = mkDefault "center";
          order = mkDefault 30;
          component = mkDefault "desktop-toggles";
          settings = mkDefault {
            command = getExe desktopToggle;
            inherit (cfg) nightLightTemp;
          };
        };

        switchblade-picker.pickers.desktop-toggles = {
          title = "Desktop Toggles";
          placeholder = "Filter desktop toggles…";
          keywords = ["nightlight" "dnd" "idle" "zen" "wlsunset" "toggles" "awake" "disturb"];
          listCommand = [(getExe desktopToggle) "picker"];
          runCommand = [(getExe desktopToggle) "{id}" "toggle"];
          niriKeybinding =
            if cfg.pickerKeybinding == null
            then null
            else {
              key = cfg.pickerKeybinding;
              title = "Desktop Toggles (Switchblade)";
              category = "Toggles";
              keywords = ["nightlight" "dnd" "idle" "zen" "wlsunset" "toggles" "switchblade"];
            };
        };
      };

      window-managers = {
        hyprland.keybindings = {
          "SUPER + CTRL + O" = {
            title = "Desktop Toggles";
            category = "Toggles";
            keywords = ["nightlight" "dnd" "idle" "zen" "wlsunset" "toggles"];
            exec = "${getExe desktopToggle} menu";
          };
        };

        niri.keybindings = {
          "Mod+Ctrl+O" = {
            title = "Desktop Toggles";
            category = "Toggles";
            keywords = ["nightlight" "dnd" "idle" "zen" "wlsunset" "toggles"];
            action.spawn = [
              (getExe desktopToggle)
              "menu"
            ];
          };
        };
      };
    };
  };
}
