{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe getExe' mkDefault mkEnableOption mkIf mkOption optionals types;

  cfg = config.modules.desktop.tools.screen-recorder;

  screen-record-toggle = pkgs.writeShellScriptBin "screen-record-toggle" ''
        set -euo pipefail

        ROFI="''${SCREEN_RECORD_ROFI_BIN:-${getExe pkgs.rofi}}"
        SLURP="''${SCREEN_RECORD_SLURP_BIN:-${getExe pkgs.slurp}}"
        WL_COPY="''${SCREEN_RECORD_WL_COPY_BIN:-${getExe' pkgs.wl-clipboard "wl-copy"}}"
        NOTIFY_SEND="''${SCREEN_RECORD_NOTIFY_SEND_BIN:-${getExe pkgs.libnotify}}"
        PKILL="''${SCREEN_RECORD_PKILL_BIN:-${getExe' pkgs.procps "pkill"}}"
        JQ="''${SCREEN_RECORD_JQ_BIN:-${getExe pkgs.jq}}"
        QS_BIN="''${SCREEN_RECORD_QS_BIN:-$(command -v qs 2>/dev/null || true)}"
        OUTPUT_DIR="''${SCREEN_RECORD_OUTPUT_DIR:-${cfg.outputDirectory}}"
        STATE_DIR="''${SCREEN_RECORD_STATE_DIR:-''${XDG_RUNTIME_DIR:-/tmp}}"
        FPS="''${SCREEN_RECORD_FPS:-${toString cfg.fps}}"
        WAYBAR_SIGNAL="''${SCREEN_RECORD_WAYBAR_SIGNAL:-${toString cfg.waybarSignal}}"

        if [ -n "''${SCREEN_RECORD_GSR_BIN:-}" ]; then
          GSR="$SCREEN_RECORD_GSR_BIN"
        elif [ -x /run/wrappers/bin/gpu-screen-recorder ]; then
          GSR="/run/wrappers/bin/gpu-screen-recorder"
        else
          GSR="${getExe cfg.recorderPackage}"
        fi

        PID_FILE="$STATE_DIR/screen-record.pid"
        META_FILE="$STATE_DIR/screen-record.meta"

        signal_waybar() {
          if [ -n "$QS_BIN" ]; then
            "$QS_BIN" ipc call widgets refresh recording >/dev/null 2>&1 || true
          fi
          "$PKILL" "-RTMIN+''${WAYBAR_SIGNAL}" waybar 2>/dev/null || true
        }

        cleanup_state() {
          ${getExe' pkgs.coreutils "rm"} -f "$PID_FILE" "$META_FILE"
        }

        is_recording() {
          if [ ! -f "$PID_FILE" ]; then
            return 1
          fi
          local pid
          pid="$(${getExe' pkgs.coreutils "cat"} "$PID_FILE" 2>/dev/null || true)"
          if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
            cleanup_state
            return 1
          fi
          return 0
        }

        format_duration() {
          local total="$1"
          if [ "$total" -lt 0 ]; then
            total=0
          fi
          local hours=$((total / 3600))
          local mins=$(((total % 3600) / 60))
          local secs=$((total % 60))
          if [ "$hours" -gt 0 ]; then
            printf '%02d:%02d:%02d' "$hours" "$mins" "$secs"
          else
            printf '%02d:%02d' "$mins" "$secs"
          fi
        }

        cmd_status() {
          if ! is_recording; then
            printf '{"text":"","class":"idle","recording":false,"elapsed":0,"duration":"","audioMode":"","outputFile":""}\n'
            return 0
          fi

          local start_time=""
          local output_file=""
          local audio_mode=""
          if [ -f "$META_FILE" ]; then
            # shellcheck disable=SC1090
            source "$META_FILE" || true
          fi

          local now
          now="$(${getExe' pkgs.coreutils "date"} +%s)"
          local elapsed=0
          if [ -n "$start_time" ]; then
            elapsed=$((now - start_time))
          fi
          local dur
          dur="$(format_duration "$elapsed")"
          local text="󰑋 ''${dur}"
          local tooltip="Recording (''${audio_mode:-No Audio})
    ''${output_file}
    Click to stop"

          "$JQ" -cn \
            --arg text "$text" \
            --arg tooltip "$tooltip" \
            --argjson elapsed "$elapsed" \
            --arg duration "$dur" \
            --arg audioMode "''${audio_mode:-No Audio}" \
            --arg outputFile "$output_file" \
            '{text: $text, tooltip: $tooltip, class: "recording", recording: true, elapsed: $elapsed, duration: $duration, audioMode: $audioMode, outputFile: $outputFile}'
        }

        cmd_stop() {
          if ! is_recording; then
            signal_waybar
            return 0
          fi

          local pid
          pid="$(${getExe' pkgs.coreutils "cat"} "$PID_FILE")"
          local output_file=""
          if [ -f "$META_FILE" ]; then
            # shellcheck disable=SC1090
            source "$META_FILE" || true
          fi

          kill -INT "$pid" 2>/dev/null || true
          local tries=0
          while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 50 ]; do
            ${getExe' pkgs.coreutils "sleep"} 0.1
            tries=$((tries + 1))
          done
          if kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
          fi

          cleanup_state
          signal_waybar

          if [ -n "$output_file" ]; then
            printf 'file://%s\n' "$output_file" | "$WL_COPY" 2>/dev/null || true
            "$NOTIFY_SEND" "Screen Recording Saved" "$output_file" || true
          else
            "$NOTIFY_SEND" "Screen Recording Stopped" || true
          fi
        }

        cmd_start() {
          local mode_arg="''${1:-}"
          local audio_choice=""
          case "$mode_arg" in
            "")
              if ! audio_choice="$(printf 'No Audio\nDesktop Audio\nDesktop + Mic\n' | "$ROFI" -dmenu -i -p "Record Audio" 2>/dev/null)" || [ -z "$audio_choice" ]; then
                exit 0
              fi
              ;;
            no-audio)
              audio_choice="No Audio"
              ;;
            desktop)
              audio_choice="Desktop Audio"
              ;;
            desktop-mic)
              audio_choice="Desktop + Mic"
              ;;
            *)
              "$NOTIFY_SEND" -u critical "Screen Recording Failed" "Unknown audio mode: $mode_arg" || true
              exit 2
              ;;
          esac

          local geom
          if ! geom="$("$SLURP" -f "%wx%h+%x+%y" 2>/dev/null)" || [ -z "$geom" ]; then
            exit 0
          fi

          ${getExe' pkgs.coreutils "mkdir"} -p "$OUTPUT_DIR" "$STATE_DIR"
          local timestamp
          timestamp="$(${getExe' pkgs.coreutils "date"} +%Y-%m-%d_%H-%M-%S)"
          local output_file="$OUTPUT_DIR/screenrecording-''${timestamp}.mp4"

          local -a gsr_args=(
            -w region
            -region "$geom"
            -f "$FPS"
            -c mp4
            -o "$output_file"
          )

          case "$audio_choice" in
            "No Audio")
              ;;
            "Desktop Audio")
              gsr_args+=(-a default_output)
              ;;
            "Desktop + Mic")
              gsr_args+=(-a "default_output|default_input")
              ;;
            *)
              "$NOTIFY_SEND" -u critical "Screen Recording Failed" "Unknown audio mode: $audio_choice" || true
              exit 1
              ;;
          esac

          ${getExe' pkgs.coreutils "nohup"} "$GSR" "''${gsr_args[@]}" >/dev/null 2>&1 &
          local pid=$!

          local start_time
          start_time="$(${getExe' pkgs.coreutils "date"} +%s)"
          printf '%s\n' "$pid" > "$PID_FILE"
          {
            printf 'start_time=%q\n' "$start_time"
            printf 'output_file=%q\n' "$output_file"
            printf 'audio_mode=%q\n' "$audio_choice"
          } > "$META_FILE"

          signal_waybar
        }

        case "''${1:-toggle}" in
          toggle)
            if is_recording; then
              cmd_stop
            else
              cmd_start
            fi
            ;;
          start)
            if ! is_recording; then
              cmd_start "''${2:-}"
            fi
            ;;
          stop)
            cmd_stop
            ;;
          status)
            cmd_status
            ;;
          *)
            printf 'Usage: screen-record-toggle [toggle|start [no-audio|desktop|desktop-mic]|stop|status]\n' >&2
            exit 2
            ;;
        esac
  '';
in {
  options.modules.desktop.tools.screen-recorder = {
    enable = mkEnableOption "lightweight hotkey screen recording with gpu-screen-recorder";

    outputDirectory = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/Videos";
      description = "Directory where screen recordings are saved.";
    };

    fps = mkOption {
      type = types.ints.positive;
      default = 60;
      description = "Target frame rate for screen recordings.";
    };

    waybarSignal = mkOption {
      type = types.ints.positive;
      default = 9;
      description = "RTMIN+N signal number sent to Waybar when recording state changes.";
    };

    recorderPackage = mkOption {
      type = types.package;
      default = pkgs.gpu-screen-recorder;
      description = "gpu-screen-recorder package to use for screen recording.";
    };

    package = mkOption {
      type = types.package;
      default = screen-record-toggle;
      readOnly = true;
      description = "The generated screen-record-toggle script package.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    modules.desktop = {
      window-managers.hyprland.keybindings."ALT + PRINT" = {
        title = "Toggle Screen Recording";
        category = "Screenshots";
        keywords = ["record" "video" "screen" "capture"];
        exec = getExe cfg.package;
      };

      window-managers.niri.keybindings."Alt+Print" = {
        title = "Toggle Screen Recording";
        category = "Screenshots & Capture";
        keywords = ["record" "video" "screen"];
        action.spawn = [(getExe cfg.package)];
      };

      extensions.waybar.recording = {
        enable = mkDefault true;
        command = mkDefault (getExe cfg.package);
        signal = mkDefault cfg.waybarSignal;
      };

      extensions.quickshell.bar.widgets.recording = {
        enable = mkDefault true;
        section = mkDefault "center";
        order = mkDefault 40;
        component = mkDefault "recording";
        settings = mkDefault {
          command = getExe cfg.package;
          inherit (cfg) outputDirectory fps;
        };
      };
    };

    home.packages = optionals pkgs.stdenv.hostPlatform.isLinux [
      cfg.package
      cfg.recorderPackage
      pkgs.slurp
      pkgs.wl-clipboard
      pkgs.libnotify
    ];
  };
}
