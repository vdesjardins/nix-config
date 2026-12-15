{
  flake,
  pkgs,
  lib,
  ...
}: let
  base = flake.homeConfigurations."vince@v";

  withOverlayEnabled = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay.enable = lib.mkForce true;
      }
    ];
  };

  withOverlayDisabled = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay.enable = lib.mkForce false;
      }
    ];
  };

  withNiriDisabled = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay.enable = lib.mkForce true;
        modules.desktop.window-managers.niri.enable = lib.mkForce false;
      }
    ];
  };

  withCustomLauncher = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay = {
          enable = lib.mkForce true;
          launcherPackage = lib.mkForce pkgs.rofi;
        };
      }
    ];
  };

  withRawFallbackBind = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay.enable = lib.mkForce true;
        wayland.windowManager.niri.settings.binds = {
          "Mod+F9" = {
            _props.hotkey-overlay-title = "Raw Unmigrated Bind";
            toggle-overview = {};
          };
          "Mod+F10" = {
            _props.hotkey-overlay-title = null;
            toggle-overview = {};
          };
        };
      }
    ];
  };

  niriBinds = home: home.config.wayland.windowManager.niri.settings.binds;
  niriKeybindings = home: home.config.modules.desktop.window-managers.niri.keybindings;
  hasPackageNamed = name: home:
    lib.any (pkg: (pkg.pname or pkg.name or "") == name) home.config.home.packages;

  rendererBin = lib.getExe withOverlayEnabled.config.modules.desktop.extensions.shortcut-overlay.rendererPackage;

  niriOverlayPkg = lib.findFirst (pkg: (pkg.pname or pkg.name or "") == "niri-shortcut-overlay") null withRawFallbackBind.config.home.packages;

  fixtureCatalog = pkgs.writeText "fixture-shortcuts.json" (builtins.toJSON {
    categoryOrder = [
      "Navigation"
      "Applications"
      "Other"
    ];
    entries = [
      {
        key = "Mod+H";
        title = "Focus Left & Right <Column>";
        category = "Navigation";
        keywords = ["left" "vim"];
        hidden = false;
      }
      {
        key = "Mod+Space";
        title = "Launch App";
        category = "Applications";
        keywords = ["rofi" "drun"];
        hidden = false;
      }
      {
        key = "Mod+Secret";
        title = "Hidden Shortcut";
        category = "Navigation";
        keywords = ["secret"];
        hidden = true;
      }
      {
        key = "Mod+Z";
        title = "Custom Section Entry";
        category = "Custom";
        keywords = ["extra"];
        hidden = false;
      }
    ];
  });
in {
  systems = lib.platforms.linux;

  assertions = {
    enabledOverridesShowShortcuts = let
      bind = (niriBinds withOverlayEnabled)."Mod+Shift+Slash";
      reg = (niriKeybindings withOverlayEnabled)."Mod+Shift+Slash";
    in
      hasPackageNamed "niri-shortcut-overlay" withOverlayEnabled
      && bind ? spawn
      && !(bind ? show-hotkey-overlay)
      && reg.action ? spawn
      && lib.hasSuffix "/bin/niri-shortcut-overlay" (builtins.head bind.spawn);

    disabledPreservesNativeOverlay = let
      bind = (niriBinds withOverlayDisabled)."Mod+Shift+Slash";
      reg = (niriKeybindings withOverlayDisabled)."Mod+Shift+Slash";
    in
      !(hasPackageNamed "niri-shortcut-overlay" withOverlayDisabled)
      && bind.show-hotkey-overlay == {}
      && !(bind ? spawn)
      && reg.action.show-hotkey-overlay == {};

    niriDisabledOmitsNiriLauncherPackage =
      !(hasPackageNamed "niri-shortcut-overlay" withNiriDisabled);

    launcherPackageOverrideRespected =
      withCustomLauncher.config.modules.desktop.extensions.shortcut-overlay.launcherPackage == pkgs.rofi;
  };

  checks.renderer =
    pkgs.runCommand "shortcut-overlay-renderer-test" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      set -euo pipefail

      ${rendererBin} --catalog ${fixtureCatalog} --dump > "$TMPDIR/fixture.out"

      python3 - "$TMPDIR/fixture.out" <<'PY'
      import pathlib, sys

      lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
      assert len(lines) == 6, f"Expected 3 headers + 3 visible rows, got {len(lines)}: {lines!r}"

      # Category ordering: Navigation -> Applications -> Custom
      assert "── Navigation ──" in lines[0] and "\x00nonselectable\x1ftrue" in lines[0]
      assert "── Applications ──" in lines[2] and "\x00nonselectable\x1ftrue" in lines[2]
      assert "── Custom ──" in lines[4] and "\x00nonselectable\x1ftrue" in lines[4]

      # Pango escaping and meta keywords
      assert "Focus Left &amp; Right &lt;Column&gt;" in lines[1]
      assert "\x00meta\x1fMod+H Focus Left & Right <Column> Navigation left vim" in lines[1]

      # Hidden entry excluded
      assert all("Hidden Shortcut" not in line for line in lines)
      PY

      # Verify raw unmigrated Niri bind fallback is included and hidden raw bind is excluded
      wrapper_text="$(cat ${niriOverlayPkg}/bin/niri-shortcut-overlay)"
      catalog_path="$(printf '%s\n' "$wrapper_text" | sed -n 's/.*--catalog \([^ ]*\) \\/\1/p')"
      test -f "$catalog_path"

      ${rendererBin} --catalog "$catalog_path" --dump > "$TMPDIR/niri.out"
      python3 - "$TMPDIR/niri.out" <<'PY'
      import pathlib, sys

      text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
      assert "Raw Unmigrated Bind" in text, "Expected raw fallback bind in Niri catalog"
      assert "Mod+F10" not in text, "Expected null hotkey-overlay-title raw bind to be hidden"
      assert "Show Shortcuts" in text, "Expected Mod+Shift+Slash title in Niri catalog"
      PY

      touch "$out"
    '';
}
