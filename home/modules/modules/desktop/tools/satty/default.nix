{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe getExe' mkEnableOption mkIf mkOption optionals types;

  cfg = config.modules.desktop.tools.satty;

  screenshot-annotate = pkgs.writeShellScriptBin "screenshot-annotate" ''
    set -euo pipefail

    SLURP="''${SATTY_SLURP_BIN:-${getExe pkgs.slurp}}"
    GRIM="''${SATTY_GRIM_BIN:-${getExe pkgs.grim}}"
    SATTY="''${SATTY_BIN:-${getExe cfg.sattyPackage}}"
    WL_COPY="''${SATTY_WL_COPY_BIN:-${getExe' pkgs.wl-clipboard "wl-copy"}}"
    OUTPUT_DIR="''${SATTY_OUTPUT_DIR:-${cfg.outputDirectory}}"

    if ! geom="$("$SLURP" 2>/dev/null)" || [ -z "$geom" ]; then
      exit 0
    fi

    ${getExe' pkgs.coreutils "mkdir"} -p "$OUTPUT_DIR"
    timestamp="$(${getExe' pkgs.coreutils "date"} +%Y-%m-%d_%H-%M-%S)"
    output_file="$OUTPUT_DIR/annotated-''${timestamp}.png"

    "$GRIM" -g "$geom" - | "$SATTY" \
      --filename - \
      --output-filename "$output_file" \
      --copy-command "$WL_COPY" \
      --resize smart \
      --early-exit
  '';
in {
  options.modules.desktop.tools.satty = {
    enable = mkEnableOption "annotated and redacted screenshot capture with satty";

    outputDirectory = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/Pictures/Screenshots";
      description = "Directory where annotated screenshots are saved.";
    };

    sattyPackage = mkOption {
      type = types.package;
      default = pkgs.satty;
      description = "Satty package to use for screenshot annotation.";
    };

    package = mkOption {
      type = types.package;
      default = screenshot-annotate;
      readOnly = true;
      description = "The generated screenshot-annotate script package.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    modules.desktop.window-managers.hyprland.keybindings."SUPER + SHIFT + PRINT" = {
      title = "Annotated Screenshot (Satty)";
      category = "Screenshots";
      keywords = ["screenshot" "annotate" "redact" "satty"];
      exec = getExe cfg.package;
    };

    wayland.windowManager.niri.extraConfig = ''
      window-rule {
          match app-id="^com\\.gabm\\.satty$"
          open-floating true
      }
    '';
    wayland.windowManager.hyprland.settings.window_rule = [
      {
        match.class = "^(com\\.gabm\\.satty)$";
        float = true;
        center = true;
      }
    ];

    modules.desktop.window-managers.niri.keybindings."Mod+Shift+Print" = {
      title = "Annotate Screenshot";
      category = "Screenshots & Capture";
      keywords = ["satty" "annotate" "draw"];
      action.spawn = [(getExe cfg.package)];
    };

    home.packages = optionals pkgs.stdenv.hostPlatform.isLinux [
      cfg.package
      cfg.sattyPackage
      pkgs.grim
      pkgs.slurp
      pkgs.wl-clipboard
    ];
  };
}
