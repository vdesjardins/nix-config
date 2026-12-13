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
          modules.desktop.tools.satty.enable = false;
        }
      ];
    }).config;

  hasSattyScript = cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "screenshot-annotate") cfg.home.packages;

  hasSattyPackage = cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "satty") cfg.home.packages;

  hyprlandHasSattyBind = cfg:
    builtins.any (
      b:
        builtins.isAttrs b
        && b ? _args
        && builtins.length b._args >= 2
        && builtins.elemAt b._args 0 == "SUPER + SHIFT + PRINT"
        && lib.hasInfix "screenshot-annotate" (builtins.elemAt b._args 1).expr
    )
    cfg.wayland.windowManager.hyprland.settings.bind;

  niriHasSattyBind = cfg:
    builtins.hasAttr "Mod+Shift+Print" cfg.wayland.windowManager.niri.settings.binds;

  hyprlandHasSattyFloatRule = cfg:
    builtins.any (
      r:
        builtins.isAttrs r
        && (r.match.class or "") == "^(com\\.gabm\\.satty)$"
        && (r.float or false)
    )
    cfg.wayland.windowManager.hyprland.settings.window_rule;

  niriHasSattyFloatRule = cfg:
    lib.hasInfix "com\\\\.gabm\\\\.satty" cfg.wayland.windowManager.niri.extraConfig;

  sattyBin = lib.getExe enabledConfig.modules.desktop.tools.satty.package;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-by-default-on-vince-v = enabledConfig.modules.desktop.tools.satty.enable;
    enabled-installs-script = hasSattyScript enabledConfig;
    enabled-installs-satty = hasSattyPackage enabledConfig;
    enabled-wires-hyprland-bind = hyprlandHasSattyBind enabledConfig;
    enabled-wires-niri-bind = niriHasSattyBind enabledConfig;
    enabled-wires-hyprland-float-rule = hyprlandHasSattyFloatRule enabledConfig;
    enabled-wires-niri-float-rule = niriHasSattyFloatRule enabledConfig;

    disabled-removes-script = !(hasSattyScript disabledConfig);
    disabled-removes-satty = !(hasSattyPackage disabledConfig);
    disabled-removes-hyprland-bind = !(hyprlandHasSattyBind disabledConfig);
    disabled-removes-niri-bind = !(niriHasSattyBind disabledConfig);
    disabled-removes-hyprland-float-rule = !(hyprlandHasSattyFloatRule disabledConfig);
    disabled-removes-niri-float-rule = !(niriHasSattyFloatRule disabledConfig);
  };

  checks.script-paths = pkgs.runCommand "screenshot-annotate-script-paths" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    cat > "$work/slurp-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    echo "10,20 300x200"
    EOF
    chmod +x "$work/slurp-ok"

    cat > "$work/slurp-cancel" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/slurp-cancel"

    cat > "$work/grim-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    # grim -g "$geom" -
    printf 'PNGDATA:%s' "$2"
    EOF
    chmod +x "$work/grim-ok"

    cat > "$work/grim-fail" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 1
    EOF
    chmod +x "$work/grim-fail"

    cat > "$work/satty-stub" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "\$@" > "$work/satty-args.txt"
    cat > "$work/satty-stdin.txt"
    EOF
    chmod +x "$work/satty-stub"

    # 1. Success path: creates output dir, pipes grim output to satty with expected flags
    out_dir="$work/nested/Screenshots"
    SATTY_SLURP_BIN="$work/slurp-ok" \
    SATTY_GRIM_BIN="$work/grim-ok" \
    SATTY_BIN="$work/satty-stub" \
    SATTY_WL_COPY_BIN="/fake/wl-copy" \
    SATTY_OUTPUT_DIR="$out_dir" \
      ${sattyBin}

    test -d "$out_dir"
    test "$(cat "$work/satty-stdin.txt")" = "PNGDATA:10,20 300x200"
    grep -Fxq -- "--filename" "$work/satty-args.txt"
    grep -Fxq -- "-" "$work/satty-args.txt"
    grep -Fxq -- "--output-filename" "$work/satty-args.txt"
    grep -Eq "^$out_dir/annotated-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.png$" "$work/satty-args.txt"
    grep -Fxq -- "--copy-command" "$work/satty-args.txt"
    grep -Fxq -- "/fake/wl-copy" "$work/satty-args.txt"
    grep -Fxq -- "--resize" "$work/satty-args.txt"
    grep -Fxq -- "smart" "$work/satty-args.txt"
    grep -Fxq -- "--early-exit" "$work/satty-args.txt"

    # 2. Cancellation path: exits 0 without invoking satty or creating output dir
    rm -rf "$work/satty-args.txt" "$work/satty-stdin.txt" "$work/cancel-dir"
    SATTY_SLURP_BIN="$work/slurp-cancel" \
    SATTY_GRIM_BIN="$work/grim-ok" \
    SATTY_BIN="$work/satty-stub" \
    SATTY_WL_COPY_BIN="/fake/wl-copy" \
    SATTY_OUTPUT_DIR="$work/cancel-dir" \
      ${sattyBin}
    test ! -e "$work/satty-args.txt"
    test ! -d "$work/cancel-dir"

    # 3. Grim error path: propagates failure via pipefail
    if SATTY_SLURP_BIN="$work/slurp-ok" \
      SATTY_GRIM_BIN="$work/grim-fail" \
      SATTY_BIN="$work/satty-stub" \
      SATTY_WL_COPY_BIN="/fake/wl-copy" \
      SATTY_OUTPUT_DIR="$out_dir" \
      ${sattyBin}; then
      echo "Expected grim failure to exit non-zero" >&2
      exit 1
    fi

    touch "$out"
  '';
}
