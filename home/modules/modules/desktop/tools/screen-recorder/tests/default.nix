{
  flake,
  lib,
  pkgs,
  ...
}: let
  enabledConfig = flake.homeConfigurations."vince@v".config;
  disabledConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.desktop.tools.screen-recorder.enable = false;
        }
      ];
    }).config;

  hasRecorderScript = cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "screen-record-toggle") cfg.home.packages;

  hyprlandHasRecordBind = cfg:
    builtins.any (
      b:
        builtins.isAttrs b
        && b ? _args
        && builtins.length b._args >= 2
        && builtins.elemAt b._args 0 == "ALT + PRINT"
        && lib.hasInfix "screen-record-toggle" (builtins.elemAt b._args 1).expr
    )
    cfg.wayland.windowManager.hyprland.settings.bind;

  niriHasRecordBind = cfg:
    builtins.hasAttr "Alt+Print" cfg.wayland.windowManager.niri.settings.binds;

  waybarHasRecording = cfg:
    builtins.elem "custom/recording" cfg.programs.waybar.settings.mainBar.modules-center
    && cfg.modules.desktop.extensions.waybar.recording.enable;

  quickshellHasRecording = cfg:
    cfg.modules.desktop.extensions.quickshell.bar.widgets ? recording
    && cfg.modules.desktop.extensions.quickshell.bar.widgets.recording.enable
    && cfg.modules.desktop.extensions.quickshell.bar.widgets.recording.component == "recording";

  recordBin = lib.getExe enabledConfig.modules.desktop.tools.screen-recorder.package;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-by-default-on-vince-v = enabledConfig.modules.desktop.tools.screen-recorder.enable;
    enabled-installs-script = hasRecorderScript enabledConfig;
    enabled-wires-hyprland-bind = hyprlandHasRecordBind enabledConfig;
    enabled-wires-niri-bind = niriHasRecordBind enabledConfig;
    enabled-wires-waybar = waybarHasRecording enabledConfig;
    enabled-wires-quickshell = quickshellHasRecording enabledConfig;
    host-enables-gsr = flake.nixosConfigurations.v.config.programs.gpu-screen-recorder.enable;

    disabled-removes-script = !(hasRecorderScript disabledConfig);
    disabled-removes-hyprland-bind = !(hyprlandHasRecordBind disabledConfig);
    disabled-removes-niri-bind = !(niriHasRecordBind disabledConfig);
    disabled-removes-waybar = !(waybarHasRecording disabledConfig);
    disabled-removes-quickshell = !(quickshellHasRecording disabledConfig);
  };

  checks.script-paths = pkgs.runCommand "screen-record-toggle-script-paths" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    cat > "$work/rofi-desktop-mic" <<'EOF'
    #!${pkgs.runtimeShell}
    printf 'Desktop + Mic\n'
    EOF
    chmod +x "$work/rofi-desktop-mic"

    cat > "$work/rofi-cancel" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/rofi-cancel"

    cat > "$work/slurp-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    printf '1280x720+10+20\n'
    EOF
    chmod +x "$work/slurp-ok"

    cat > "$work/gsr-stub" <<EOF
    #!${lib.getExe pkgs.python3}
    import pathlib, signal, sys, time
    pathlib.Path("$work/gsr-args.txt").write_text("\n".join(sys.argv[1:]) + "\n")
    def on_int(signum, frame):
        pathlib.Path("$work/gsr-signal.txt").write_text("SIGINT\n")
        sys.exit(0)
    signal.signal(signal.SIGINT, on_int)
    time.sleep(30)
    EOF
    chmod +x "$work/gsr-stub"

    cat > "$work/wl-copy-stub" <<EOF
    #!${pkgs.runtimeShell}
    cat > "$work/clipboard.txt"
    EOF
    chmod +x "$work/wl-copy-stub"

    cat > "$work/notify-stub" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "\$*" >> "$work/notify.txt"
    EOF
    chmod +x "$work/notify-stub"

    cat > "$work/pkill-stub" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "\$*" >> "$work/pkill.txt"
    EOF
    chmod +x "$work/pkill-stub"

    cat > "$work/qs-stub" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "\$*" >> "$work/qs.txt"
    EOF
    chmod +x "$work/qs-stub"

    state_dir="$work/state"
    out_dir="$work/videos"

    # 1. Idle status returns empty text, idle class, and structured recording=false
    idle_json="$(
      SCREEN_RECORD_STATE_DIR="$state_dir" \
      ${recordBin} status
    )"
    test "$(${lib.getExe pkgs.jq} -r '.text' <<< "$idle_json")" = ""
    test "$(${lib.getExe pkgs.jq} -r '.class' <<< "$idle_json")" = "idle"
    ${lib.getExe pkgs.jq} -e '.recording == false and .elapsed == 0' <<< "$idle_json" >/dev/null

    # 2. Cancellation in rofi exits 0 without creating output dir or PID file
    SCREEN_RECORD_STATE_DIR="$state_dir" \
    SCREEN_RECORD_OUTPUT_DIR="$out_dir" \
    SCREEN_RECORD_ROFI_BIN="$work/rofi-cancel" \
    SCREEN_RECORD_SLURP_BIN="$work/slurp-ok" \
    SCREEN_RECORD_GSR_BIN="$work/gsr-stub" \
    SCREEN_RECORD_PKILL_BIN="$work/pkill-stub" \
      ${recordBin}
    test ! -e "$state_dir/screen-record.pid"
    test ! -d "$out_dir"

    # 3. Start recording with Desktop + Mic
    SCREEN_RECORD_STATE_DIR="$state_dir" \
    SCREEN_RECORD_OUTPUT_DIR="$out_dir" \
    SCREEN_RECORD_ROFI_BIN="$work/rofi-desktop-mic" \
    SCREEN_RECORD_SLURP_BIN="$work/slurp-ok" \
    SCREEN_RECORD_GSR_BIN="$work/gsr-stub" \
    SCREEN_RECORD_WL_COPY_BIN="$work/wl-copy-stub" \
    SCREEN_RECORD_NOTIFY_SEND_BIN="$work/notify-stub" \
    SCREEN_RECORD_PKILL_BIN="$work/pkill-stub" \
    SCREEN_RECORD_QS_BIN="$work/qs-stub" \
      ${recordBin}

    test -f "$state_dir/screen-record.pid"
    test -d "$out_dir"
    for _ in $(seq 1 50); do
      [ -f "$work/gsr-args.txt" ] && break
      sleep 0.1
    done
    grep -Fxq -- "-w" "$work/gsr-args.txt"
    grep -Fxq -- "region" "$work/gsr-args.txt"
    grep -Fxq -- "-region" "$work/gsr-args.txt"
    grep -Fxq -- "1280x720+10+20" "$work/gsr-args.txt"
    grep -Fxq -- "default_output|default_input" "$work/gsr-args.txt"
    grep -Fxq -- "-RTMIN+9 waybar" "$work/pkill.txt"
    grep -Fxq -- "ipc call widgets refresh recording" "$work/qs.txt"

    # 4. Active status returns recording class, duration, and structured fields
    active_json="$(
      SCREEN_RECORD_STATE_DIR="$state_dir" \
      ${recordBin} status
    )"
    test "$(${lib.getExe pkgs.jq} -r '.class' <<< "$active_json")" = "recording"
    ${lib.getExe pkgs.jq} -e '.recording == true and .audioMode == "Desktop + Mic" and (.outputFile | endswith(".mp4"))' <<< "$active_json" >/dev/null
    ${lib.getExe pkgs.jq} -r '.text' <<< "$active_json" | grep -Eq '00:[0-9]{2}'

    # 5. Toggle while recording stops cleanly with SIGINT, notifies, and copies file URI
    SCREEN_RECORD_STATE_DIR="$state_dir" \
    SCREEN_RECORD_OUTPUT_DIR="$out_dir" \
    SCREEN_RECORD_WL_COPY_BIN="$work/wl-copy-stub" \
    SCREEN_RECORD_NOTIFY_SEND_BIN="$work/notify-stub" \
    SCREEN_RECORD_PKILL_BIN="$work/pkill-stub" \
    SCREEN_RECORD_QS_BIN="$work/qs-stub" \
      ${recordBin}

    test ! -e "$state_dir/screen-record.pid"
    test "$(cat "$work/gsr-signal.txt")" = "SIGINT"
    grep -Eq "^file://$out_dir/screenrecording-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.mp4$" "$work/clipboard.txt"
    grep -Fq "Screen Recording Saved" "$work/notify.txt"

    # 6. Direct start subcommand bypasses Rofi (used by Quickshell Quick Settings)
    rm -f "$work/gsr-args.txt" "$work/gsr-signal.txt"
    SCREEN_RECORD_STATE_DIR="$state_dir" \
    SCREEN_RECORD_OUTPUT_DIR="$out_dir" \
    SCREEN_RECORD_ROFI_BIN="$work/rofi-cancel" \
    SCREEN_RECORD_SLURP_BIN="$work/slurp-ok" \
    SCREEN_RECORD_GSR_BIN="$work/gsr-stub" \
    SCREEN_RECORD_PKILL_BIN="$work/pkill-stub" \
    SCREEN_RECORD_QS_BIN="$work/qs-stub" \
      ${recordBin} start no-audio
    test -f "$state_dir/screen-record.pid"
    SCREEN_RECORD_STATE_DIR="$state_dir" \
    SCREEN_RECORD_WL_COPY_BIN="$work/wl-copy-stub" \
    SCREEN_RECORD_NOTIFY_SEND_BIN="$work/notify-stub" \
    SCREEN_RECORD_PKILL_BIN="$work/pkill-stub" \
    SCREEN_RECORD_QS_BIN="$work/qs-stub" \
      ${recordBin} stop
    test ! -e "$state_dir/screen-record.pid"

    touch "$out"
  '';
}
