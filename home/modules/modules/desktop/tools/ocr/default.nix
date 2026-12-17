{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe getExe' mkEnableOption mkIf mkOption optionals types;

  cfg = config.modules.desktop.tools.ocr;

  ocr-region = pkgs.writeShellScriptBin "ocr-region" ''
    set -euo pipefail

    SLURP="''${OCR_SLURP_BIN:-${getExe pkgs.slurp}}"
    GRIM="''${OCR_GRIM_BIN:-${getExe pkgs.grim}}"
    TESSERACT="''${OCR_TESSERACT_BIN:-${getExe cfg.tesseractPackage}}"
    WL_COPY="''${OCR_WL_COPY_BIN:-${getExe' pkgs.wl-clipboard "wl-copy"}}"
    NOTIFY_SEND="''${OCR_NOTIFY_SEND_BIN:-${getExe pkgs.libnotify}}"

    if ! geom="$("$SLURP" 2>/dev/null)" || [ -z "$geom" ]; then
      exit 0
    fi

    tmp_img="$(${getExe' pkgs.coreutils "mktemp"} --suffix=.png)"
    trap '${getExe' pkgs.coreutils "rm"} -f "$tmp_img"' EXIT

    if ! "$GRIM" -g "$geom" "$tmp_img" 2>/dev/null; then
      "$NOTIFY_SEND" -u critical "OCR Failed" "Failed to capture screen region" || true
      exit 1
    fi

    if ! raw_text="$("$TESSERACT" "$tmp_img" stdout -l "${cfg.language}" --psm 6 2>/dev/null)"; then
      "$NOTIFY_SEND" -u critical "OCR Failed" "Tesseract failed to process image" || true
      exit 1
    fi

    text="$(printf '%s' "$raw_text" | ${getExe pkgs.gnused} -e 's/[[:space:]]*$//')"
    if [ -z "$text" ]; then
      "$NOTIFY_SEND" "OCR: No text detected" || true
      exit 0
    fi

    if ! printf '%s' "$text" | "$WL_COPY"; then
      "$NOTIFY_SEND" -u critical "OCR Failed" "Failed to copy text to clipboard" || true
      exit 1
    fi

    char_count=''${#text}
    "$NOTIFY_SEND" "OCR Copied" "Extracted ''${char_count} characters" || true
  '';
in {
  options.modules.desktop.tools.ocr = {
    enable = mkEnableOption "offline region OCR capture";

    language = mkOption {
      type = types.str;
      default = "eng";
      description = "Tesseract language code(s) to use for OCR.";
    };

    tesseractPackage = mkOption {
      type = types.package;
      default = pkgs.tesseract;
      description = "Tesseract package to use for OCR.";
    };

    package = mkOption {
      type = types.package;
      default = ocr-region;
      readOnly = true;
      description = "The generated ocr-region script package.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    modules.desktop.window-managers.hyprland.keybindings."SUPER + CTRL + PRINT" = {
      title = "OCR Region";
      category = "Screenshots";
      keywords = ["ocr" "text" "extract" "screenshot"];
      exec = getExe cfg.package;
    };

    modules.desktop.window-managers.niri.keybindings."Mod+Ctrl+Print" = {
      title = "OCR Region";
      category = "Screenshots & Capture";
      keywords = ["ocr" "text" "capture"];
      action.spawn = [(getExe cfg.package)];
    };

    home.packages = optionals pkgs.stdenv.hostPlatform.isLinux [
      cfg.package
      cfg.tesseractPackage
      pkgs.grim
      pkgs.slurp
      pkgs.wl-clipboard
      pkgs.libnotify
    ];
  };
}
