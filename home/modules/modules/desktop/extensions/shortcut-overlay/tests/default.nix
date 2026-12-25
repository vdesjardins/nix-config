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

  withHyprlandDisabled = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay.enable = lib.mkForce true;
        modules.desktop.window-managers.hyprland.enable = lib.mkForce false;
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
        modules.desktop = {
          extensions.shortcut-overlay.enable = lib.mkForce true;
          window-managers = {
            niri.keybindings."Mod+B".executable = lib.mkForce false;
            hyprland.keybindings."SUPER + B".executable = lib.mkForce false;
          };
        };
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

  withSafetyFilterEnabled = base.extendModules {
    modules = [
      {
        modules.desktop.extensions.shortcut-overlay = {
          enable = lib.mkForce true;
          safetyFilter.enable = lib.mkForce true;
        };
      }
    ];
  };

  niriBinds = home: home.config.wayland.windowManager.niri.settings.binds;
  niriKeybindings = home: home.config.modules.desktop.window-managers.niri.keybindings;
  hyprlandKeybindings = home: home.config.modules.desktop.window-managers.hyprland.keybindings;
  hyprlandLua = home: home.config.xdg.configFile."hypr/hyprland.lua".text;
  hasPackageNamed = name: home:
    lib.any (pkg: (pkg.pname or pkg.name or "") == name) home.config.home.packages;

  rendererBin = lib.getExe withOverlayEnabled.config.modules.desktop.extensions.shortcut-overlay.rendererPackage;

  niriOverlayPkg = lib.findFirst (pkg: (pkg.pname or pkg.name or "") == "niri-shortcut-overlay") null withRawFallbackBind.config.home.packages;
  niriSafetyOverlayPkg = lib.findFirst (pkg: (pkg.pname or pkg.name or "") == "niri-shortcut-overlay") null withSafetyFilterEnabled.config.home.packages;
  hyprlandOverlayPkg = lib.findFirst (pkg: (pkg.pname or pkg.name or "") == "hyprland-shortcut-overlay") null withRawFallbackBind.config.home.packages;
  hyprlandSafetyOverlayPkg = lib.findFirst (pkg: (pkg.pname or pkg.name or "") == "hyprland-shortcut-overlay") null withSafetyFilterEnabled.config.home.packages;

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
      !(hasPackageNamed "niri-shortcut-overlay" withNiriDisabled)
      && hasPackageNamed "hyprland-shortcut-overlay" withNiriDisabled;

    enabledOverridesHyprlandShowShortcuts = let
      reg = (hyprlandKeybindings withOverlayEnabled)."SUPER + SHIFT + Slash";
    in
      hasPackageNamed "hyprland-shortcut-overlay" withOverlayEnabled
      && lib.hasSuffix "/bin/hyprland-shortcut-overlay" reg.exec
      && lib.hasInfix "/bin/hyprland-shortcut-overlay" (hyprlandLua withOverlayEnabled);

    disabledPreservesHyprlandFallbackOverlay = let
      reg = (hyprlandKeybindings withOverlayDisabled)."SUPER + SHIFT + Slash";
    in
      !(hasPackageNamed "hyprland-shortcut-overlay" withOverlayDisabled)
      && lib.hasSuffix "/bin/hyprland-help-keybinds" reg.exec
      && lib.hasInfix "/bin/hyprland-help-keybinds" (hyprlandLua withOverlayDisabled);

    hyprlandDisabledOmitsHyprlandLauncherPackage =
      !(hasPackageNamed "hyprland-shortcut-overlay" withHyprlandDisabled)
      && hasPackageNamed "niri-shortcut-overlay" withHyprlandDisabled;

    launcherPackageOverrideRespected =
      withCustomLauncher.config.modules.desktop.extensions.shortcut-overlay.launcherPackage == pkgs.rofi;

    safetyFilterDisabledByDefault =
      !withOverlayEnabled.config.modules.desktop.extensions.shortcut-overlay.safetyFilter.enable;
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

      # Unit-test row-index-to-entry mapping with section headers and execute-on-select via fake rofi
      python3 - "${../render-shortcuts.py}" "${rendererBin}" "$TMPDIR" <<'PY'
      import importlib.util, json, os, pathlib, stat, subprocess, sys, time

      script_path, renderer_bin, tmp_str = sys.argv[1], sys.argv[2], sys.argv[3]
      tmp = pathlib.Path(tmp_str)

      spec = importlib.util.spec_from_file_location("render_shortcuts", script_path)
      mod = importlib.util.module_from_spec(spec)
      spec.loader.exec_module(mod)

      exec_marker = tmp / "exec.marker"
      shell_marker = tmp / "shell.marker"
      rofi_args_file = tmp / "rofi.args"

      catalog = {
          "categoryOrder": ["Navigation", "Applications"],
          "entries": [
              {
                  "key": "Mod+H",
                  "title": "Focus Left",
                  "category": "Navigation",
                  "keywords": [],
                  "hidden": False,
                  "exec": [sys.executable, "-c", f"import pathlib; pathlib.Path({str(exec_marker)!r}).write_text('exec-ok')"],
              },
              {
                  "key": "Mod+Hidden",
                  "title": "Hidden Action",
                  "category": "Navigation",
                  "keywords": [],
                  "hidden": True,
                  "shell": "echo should-not-appear",
              },
              {
                  "key": "Mod+Space",
                  "title": "Launch Shell",
                  "category": "Applications",
                  "keywords": [],
                  "hidden": False,
                  "shell": f"printf 'shell-ok' > {str(shell_marker)!r}",
              },
              {
                  "key": "Mod+Help",
                  "title": "Show Shortcuts",
                  "category": "Applications",
                  "keywords": [],
                  "hidden": False,
              },
          ],
      }

      rows, row_entries = mod.build_rows(catalog)
      # Expected layout:
      # 0: Navigation header (None)
      # 1: Mod+H (Focus Left)
      # 2: Applications header (None)
      # 3: Mod+Space (Launch Shell)
      # 4: Mod+Shift+Slash (Show Shortcuts)
      assert len(rows) == 5 and len(row_entries) == 5
      assert mod.select_entry(row_entries, "0") is None
      assert mod.select_entry(row_entries, "1")["key"] == "Mod+H"
      assert mod.select_entry(row_entries, "2") is None
      assert mod.select_entry(row_entries, "3")["key"] == "Mod+Space"
      assert mod.select_entry(row_entries, "4")["key"] == "Mod+Help"
      assert mod.select_entry(row_entries, "") is None
      assert mod.select_entry(row_entries, "-1") is None
      assert mod.select_entry(row_entries, "99") is None
      assert mod.select_entry(row_entries, "not-an-int") is None

      catalog_file = tmp / "exec-catalog.json"
      catalog_file.write_text(json.dumps(catalog), encoding="utf-8")

      fake_rofi = tmp / "fake-rofi"
      fake_rofi.write_text(
          f"""#!{sys.executable}
      import os, pathlib, sys
      pathlib.Path({str(rofi_args_file)!r}).write_text(repr(sys.argv[1:]), encoding="utf-8")
      sys.stdin.read()
      rc = int(os.environ.get("FAKE_ROFI_RC", "0"))
      out = os.environ.get("FAKE_ROFI_OUT", "")
      if out:
          sys.stdout.write(out + "\\n")
      raise SystemExit(rc)
      """.replace("      ", ""),
          encoding="utf-8",
      )
      fake_rofi.chmod(fake_rofi.stat().st_mode | stat.S_IXUSR)

      def wait_for(path: pathlib.Path, timeout: float = 5.0) -> str:
          deadline = time.monotonic() + timeout
          while time.monotonic() < deadline:
              if path.exists():
                  return path.read_text(encoding="utf-8")
              time.sleep(0.05)
          raise AssertionError(f"Timed out waiting for {path}")

      # 1. Selecting exec entry (row 1) passes -format i and runs exec argv
      env = dict(os.environ, FAKE_ROFI_RC="0", FAKE_ROFI_OUT="1")
      subprocess.run([renderer_bin, "--catalog", str(catalog_file), "--rofi", str(fake_rofi)], env=env, check=True)
      assert wait_for(exec_marker) == "exec-ok"
      rofi_args = rofi_args_file.read_text(encoding="utf-8")
      assert "'-format', 'i'" in rofi_args, f"Expected -format i in rofi args: {rofi_args}"

      # 2. Selecting shell entry (row 3) runs shell command
      env = dict(os.environ, FAKE_ROFI_RC="0", FAKE_ROFI_OUT="3")
      subprocess.run([renderer_bin, "--catalog", str(catalog_file), "--rofi", str(fake_rofi)], env=env, check=True)
      assert wait_for(shell_marker) == "shell-ok"

      # 3. Esc/cancel (non-zero exit code) executes nothing
      exec_marker.unlink()
      env = dict(os.environ, FAKE_ROFI_RC="1", FAKE_ROFI_OUT="1")
      subprocess.run([renderer_bin, "--catalog", str(catalog_file), "--rofi", str(fake_rofi)], env=env, check=True)
      time.sleep(0.2)
      assert not exec_marker.exists(), "Esc/cancel must not execute selected entry"

      # 4. Selecting header (row 0) or non-executable entry (row 4) executes nothing
      for idx in ("0", "4"):
          env = dict(os.environ, FAKE_ROFI_RC="0", FAKE_ROFI_OUT=idx)
          subprocess.run([renderer_bin, "--catalog", str(catalog_file), "--rofi", str(fake_rofi)], env=env, check=True)
      PY

      # Verify raw unmigrated Niri bind fallback and Niri action compilation
      wrapper_text="$(cat ${niriOverlayPkg}/bin/niri-shortcut-overlay)"
      catalog_path="$(printf '%s\n' "$wrapper_text" | sed -n 's/.*--catalog \([^ ]*\) \\/\1/p')"
      test -f "$catalog_path"

      safety_wrapper_text="$(cat ${niriSafetyOverlayPkg}/bin/niri-shortcut-overlay)"
      safety_catalog_path="$(printf '%s\n' "$safety_wrapper_text" | sed -n 's/.*--catalog \([^ ]*\) \\/\1/p')"
      test -f "$safety_catalog_path"

      ${rendererBin} --catalog "$catalog_path" --dump > "$TMPDIR/niri.out"
      python3 - "$TMPDIR/niri.out" "$catalog_path" "$safety_catalog_path" <<'PY'
      import json, pathlib, sys

      text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
      assert "Raw Unmigrated Bind" in text, "Expected raw fallback bind in Niri catalog"
      assert "Mod+F10" not in text, "Expected null hotkey-overlay-title raw bind to be hidden"
      assert "Show Shortcuts" in text, "Expected Mod+Shift+Slash title in Niri catalog"

      catalog = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
      by_key = {e["key"]: e for e in catalog["entries"]}

      # spawn -> exec list
      assert by_key["Mod+Return"]["exec"] == ["ghostty"]

      # spawn-sh -> shell string
      assert "yazi" in by_key["Mod+Shift+F"]["shell"]

      # Native Niri actions
      overview_exec = by_key["Mod+Shift+Space"]["exec"]
      assert overview_exec[0].endswith("/bin/niri") and overview_exec[1:] == ["msg", "action", "toggle-overview"]

      ws1_exec = by_key["Mod+1"]["exec"]
      assert ws1_exec[0].endswith("/bin/niri") and ws1_exec[1:] == ["msg", "action", "focus-workspace", "1"]

      dec_width_exec = by_key["Mod+Alt+H"]["exec"]
      assert dec_width_exec[0].endswith("/bin/niri") and dec_width_exec[1:] == ["msg", "action", "set-column-width", "--", "-10"]

      # KDL properties survive as CLI options
      move_exec = by_key["Mod+Shift+1"]["exec"]
      assert move_exec[1:] == ["msg", "action", "move-column-to-workspace", "--focus", "false", "1"]
      down_exec = by_key["Mod+Ctrl+Page_Down"]["exec"]
      assert down_exec[1:] == ["msg", "action", "move-column-to-workspace-down", "--focus", "false"]

      # Raw fallback bind also compiles action
      raw_exec = by_key["Mod+F9"]["exec"]
      assert raw_exec[0].endswith("/bin/niri") and raw_exec[1:] == ["msg", "action", "toggle-overview"]

      # Self-trigger Mod+Shift+Slash omits exec/shell to avoid recursion/self-relaunch
      assert "exec" not in by_key["Mod+Shift+Slash"] and "shell" not in by_key["Mod+Shift+Slash"]

      # Per-binding executable = false omits exec/shell
      assert "exec" not in by_key["Mod+B"] and "shell" not in by_key["Mod+B"]

      # Safety filter is disabled by default -> close-window IS executable by default
      close_exec = by_key["Mod+Shift+Q"]["exec"]
      assert close_exec[0].endswith("/bin/niri") and close_exec[1:] == ["msg", "action", "close-window"]

      # Safety filter enabled -> close-window omits exec/shell, safe actions remain executable
      safety_catalog = json.loads(pathlib.Path(sys.argv[3]).read_text(encoding="utf-8"))
      safety_by_key = {e["key"]: e for e in safety_catalog["entries"]}
      assert "exec" not in safety_by_key["Mod+Shift+Q"] and "shell" not in safety_by_key["Mod+Shift+Q"]
      assert safety_by_key["Mod+Return"]["exec"] == ["ghostty"]
      PY

      # Verify Hyprland catalog generation, action compilation, and safety filter
      hypr_wrapper_text="$(cat ${hyprlandOverlayPkg}/bin/hyprland-shortcut-overlay)"
      hypr_catalog_path="$(printf '%s\n' "$hypr_wrapper_text" | sed -n 's/.*--catalog \([^ ]*\) \\/\1/p')"
      test -f "$hypr_catalog_path"

      hypr_safety_wrapper_text="$(cat ${hyprlandSafetyOverlayPkg}/bin/hyprland-shortcut-overlay)"
      hypr_safety_catalog_path="$(printf '%s\n' "$hypr_safety_wrapper_text" | sed -n 's/.*--catalog \([^ ]*\) \\/\1/p')"
      test -f "$hypr_safety_catalog_path"

      ${rendererBin} --catalog "$hypr_catalog_path" --dump > "$TMPDIR/hyprland.out"
      python3 - "$TMPDIR/hyprland.out" "$hypr_catalog_path" "$hypr_safety_catalog_path" <<'PY'
      import json, pathlib, sys

      text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
      assert "Show Keybindings Help" in text, "Expected SUPER + SHIFT + Slash title in Hyprland catalog"
      assert "Open Terminal" in text, "Expected Open Terminal in Hyprland catalog"

      catalog = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
      by_key = {e["key"]: e for e in catalog["entries"]}

      # exec -> shell string
      assert by_key["SUPER + return"]["shell"] == "ghostty"

      # Native Hyprland Lua actions -> hyprctl dispatch exec
      focus_exec = by_key["SUPER + h"]["exec"]
      assert focus_exec[0].endswith("/bin/hyprctl") and focus_exec[1:] == ["dispatch", "movefocus", "l"]

      ws1_exec = by_key["SUPER + 1"]["exec"]
      assert ws1_exec[0].endswith("/bin/hyprctl") and ws1_exec[1:] == ["dispatch", "workspace", "1"]

      move_ws1_exec = by_key["SUPER + SHIFT + 1"]["exec"]
      assert move_ws1_exec[0].endswith("/bin/hyprctl") and move_ws1_exec[1:] == ["dispatch", "movetoworkspacesilent", "1"]

      # Mouse/unmapped actions omit exec/shell
      assert "exec" not in by_key["SUPER + mouse:272"] and "shell" not in by_key["SUPER + mouse:272"]

      # Self-trigger SUPER + SHIFT + Slash omits exec/shell to avoid recursion/self-relaunch
      assert "exec" not in by_key["SUPER + SHIFT + Slash"] and "shell" not in by_key["SUPER + SHIFT + Slash"]

      # Per-binding executable = false omits exec/shell
      assert "exec" not in by_key["SUPER + B"] and "shell" not in by_key["SUPER + B"]

      # Safety filter is disabled by default -> close/exit ARE executable by default
      close_exec = by_key["SUPER + SHIFT + q"]["exec"]
      assert close_exec[0].endswith("/bin/hyprctl") and close_exec[1:] == ["dispatch", "killactive"]
      assert "dispatch exit" in by_key["SUPER + SHIFT + E"]["shell"]

      # Safety filter enabled -> close/exit omit exec/shell, safe actions remain executable
      safety_catalog = json.loads(pathlib.Path(sys.argv[3]).read_text(encoding="utf-8"))
      safety_by_key = {e["key"]: e for e in safety_catalog["entries"]}
      assert "exec" not in safety_by_key["SUPER + SHIFT + q"] and "shell" not in safety_by_key["SUPER + SHIFT + q"]
      assert "exec" not in safety_by_key["SUPER + SHIFT + E"] and "shell" not in safety_by_key["SUPER + SHIFT + E"]
      assert safety_by_key["SUPER + return"]["shell"] == "ghostty"
      PY

      touch "$out"
    '';
}
