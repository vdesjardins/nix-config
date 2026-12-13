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
          modules.desktop.tools.ocr.enable = false;
        }
      ];
    }).config;

  hasOcrPackage = cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "ocr-region") cfg.home.packages;

  hyprlandHasOcrBind = cfg:
    builtins.any (
      b:
        builtins.isAttrs b
        && b ? _args
        && builtins.length b._args >= 2
        && builtins.elemAt b._args 0 == "SUPER + CTRL + PRINT"
        && lib.hasInfix "ocr-region" (builtins.elemAt b._args 1).expr
    )
    cfg.wayland.windowManager.hyprland.settings.bind;

  niriHasOcrBind = cfg:
    builtins.hasAttr "Mod+Ctrl+Print" cfg.wayland.windowManager.niri.settings.binds;

  ocrBin = lib.getExe enabledConfig.modules.desktop.tools.ocr.package;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-by-default-on-vince-v = enabledConfig.modules.desktop.tools.ocr.enable;
    enabled-installs-package = hasOcrPackage enabledConfig;
    enabled-wires-hyprland-bind = hyprlandHasOcrBind enabledConfig;
    enabled-wires-niri-bind = niriHasOcrBind enabledConfig;

    disabled-removes-package = !(hasOcrPackage disabledConfig);
    disabled-removes-hyprland-bind = !(hyprlandHasOcrBind disabledConfig);
    disabled-removes-niri-bind = !(niriHasOcrBind disabledConfig);
  };

  checks.script-paths = pkgs.runCommand "ocr-region-script-paths" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    # Common stubs
    cat > "$work/slurp-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    echo "10,20 100x50"
    EOF
    chmod +x "$work/slurp-ok"

    cat > "$work/slurp-cancel" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/slurp-cancel"

    cat > "$work/grim-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    # grim -g "$geom" "$tmp_img"
    touch "$3"
    EOF
    chmod +x "$work/grim-ok"

    cat > "$work/grim-fail" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/grim-fail"

    cat > "$work/tesseract-text" <<'EOF'
    #!${pkgs.runtimeShell}
    printf 'Hello OCR World   \n\n'
    EOF
    chmod +x "$work/tesseract-text"

    cat > "$work/tesseract-empty" <<'EOF'
    #!${pkgs.runtimeShell}
    printf '   \n\t\n'
    EOF
    chmod +x "$work/tesseract-empty"

    cat > "$work/tesseract-fail" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/tesseract-fail"

    cat > "$work/wl-copy-stub" <<EOF
    #!${pkgs.runtimeShell}
    cat > "$work/clipboard.txt"
    EOF
    chmod +x "$work/wl-copy-stub"

    cat > "$work/notify-stub" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "\$*" >> "$work/notifications.txt"
    EOF
    chmod +x "$work/notify-stub"

    # 1. Success path
    rm -f "$work/clipboard.txt" "$work/notifications.txt"
    OCR_SLURP_BIN="$work/slurp-ok" \
    OCR_GRIM_BIN="$work/grim-ok" \
    OCR_TESSERACT_BIN="$work/tesseract-text" \
    OCR_WL_COPY_BIN="$work/wl-copy-stub" \
    OCR_NOTIFY_SEND_BIN="$work/notify-stub" \
      ${ocrBin}
    test "$(cat "$work/clipboard.txt")" = "Hello OCR World"
    grep -Fq "OCR Copied Extracted 15 characters" "$work/notifications.txt"

    # 2. No text path
    rm -f "$work/clipboard.txt" "$work/notifications.txt"
    OCR_SLURP_BIN="$work/slurp-ok" \
    OCR_GRIM_BIN="$work/grim-ok" \
    OCR_TESSERACT_BIN="$work/tesseract-empty" \
    OCR_WL_COPY_BIN="$work/wl-copy-stub" \
    OCR_NOTIFY_SEND_BIN="$work/notify-stub" \
      ${ocrBin}
    test ! -e "$work/clipboard.txt"
    grep -Fq "OCR: No text detected" "$work/notifications.txt"

    # 3. Cancellation path
    rm -f "$work/clipboard.txt" "$work/notifications.txt"
    OCR_SLURP_BIN="$work/slurp-cancel" \
    OCR_GRIM_BIN="$work/grim-ok" \
    OCR_TESSERACT_BIN="$work/tesseract-text" \
    OCR_WL_COPY_BIN="$work/wl-copy-stub" \
    OCR_NOTIFY_SEND_BIN="$work/notify-stub" \
      ${ocrBin}
    test ! -e "$work/clipboard.txt"
    test ! -e "$work/notifications.txt"

    # 4. Grim error path
    rm -f "$work/clipboard.txt" "$work/notifications.txt"
    if OCR_SLURP_BIN="$work/slurp-ok" \
      OCR_GRIM_BIN="$work/grim-fail" \
      OCR_TESSERACT_BIN="$work/tesseract-text" \
      OCR_WL_COPY_BIN="$work/wl-copy-stub" \
      OCR_NOTIFY_SEND_BIN="$work/notify-stub" \
      ${ocrBin}; then
      echo "Expected grim failure to exit non-zero" >&2
      exit 1
    fi
    grep -Fq -- "-u critical OCR Failed Failed to capture screen region" "$work/notifications.txt"

    # 5. Tesseract error path
    rm -f "$work/clipboard.txt" "$work/notifications.txt"
    if OCR_SLURP_BIN="$work/slurp-ok" \
      OCR_GRIM_BIN="$work/grim-ok" \
      OCR_TESSERACT_BIN="$work/tesseract-fail" \
      OCR_WL_COPY_BIN="$work/wl-copy-stub" \
      OCR_NOTIFY_SEND_BIN="$work/notify-stub" \
      ${ocrBin}; then
      echo "Expected tesseract failure to exit non-zero" >&2
      exit 1
    fi
    grep -Fq -- "-u critical OCR Failed Tesseract failed to process image" "$work/notifications.txt"

    touch "$out"
  '';
}
