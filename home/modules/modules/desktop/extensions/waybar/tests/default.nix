{
  flake,
  pkgs,
  lib,
  ...
}: let
  fixture = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      ../default.nix
      {
        home = {
          username = "waybar-test";
          homeDirectory = "/home/waybar-test";
          stateVersion = "24.11";
        };
        modules.desktop.extensions.waybar = {
          enable = true;
          font = "mononoki Nerd Font";
        };
      }
    ];
  };
  enabled = fixture.extendModules {
    modules = [{modules.desktop.extensions.waybar.music.enable = true;}];
  };
  disabled = enabled.extendModules {
    modules = [{modules.desktop.extensions.waybar.music.enable = lib.mkForce false;}];
  };
  noWaybar = enabled.extendModules {
    modules = [{modules.desktop.extensions.waybar.enable = lib.mkForce false;}];
  };
  customized = enabled.extendModules {
    modules = [
      {
        modules.desktop.extensions.waybar.music = {
          player = "spotifyd";
          ignoredPlayers = ["firefox"];
          maxLength = 30;
        };
      }
    ];
  };
  aiUsageEnabled = fixture.extendModules {
    modules = [{modules.desktop.extensions.waybar.aiUsage.enable = true;}];
  };
  aiUsageDisabled = aiUsageEnabled.extendModules {
    modules = [{modules.desktop.extensions.waybar.aiUsage.enable = lib.mkForce false;}];
  };
  aiUsageNoWaybar = aiUsageEnabled.extendModules {
    modules = [{modules.desktop.extensions.waybar.enable = lib.mkForce false;}];
  };
  aiUsageCustom = fixture.extendModules {
    modules = [
      {
        modules.desktop.extensions.waybar.aiUsage = {
          enable = true;
          signal = 12;
        };
      }
    ];
  };
  bar = home: home.config.programs.waybar.settings.mainBar or {};
  hasPlayerctl = home: lib.any (package: lib.getName package == "playerctl") home.config.home.packages;
  inherit (bar enabled) mpris network wireplumber;
  aiUsageWidget = (bar aiUsageEnabled)."custom/ai-usage";
  aiUsageCustomWidget = (bar aiUsageCustom)."custom/ai-usage";
  popoverPython = pkgs.python3.withPackages (ps: [ps.pygobject3]);
  popoverTypelibPath = lib.makeSearchPathOutput "out" "lib/girepository-1.0" [
    pkgs.gtk3
    pkgs.gtk-layer-shell
    pkgs.pango
    pkgs.gdk-pixbuf
    pkgs.atk
    pkgs.harfbuzz
    pkgs.gobject-introspection
  ];
in {
  systems = lib.platforms.linux;
  checks = {
    ai-usage-render =
      pkgs.runCommand "waybar-ai-usage-render" {
        nativeBuildInputs = [pkgs.python3];
        script = ../ai-usage.py;
        popover = ../ai-usage-popover.py;
        tests = ./test_ai_usage.py;
      } ''
        AI_USAGE_SCRIPT=$script AI_USAGE_POPOVER_SCRIPT=$popover python3 -I $tests
        touch $out
      '';
    ai-usage-popover-gtk =
      pkgs.runCommand "waybar-ai-usage-popover-gtk" {
        nativeBuildInputs = [popoverPython];
        css = ../ai-usage-popover.css;
        popover = ../ai-usage-popover.py;
        script = ../ai-usage.py;
        wrapper = aiUsageWidget.on-click;
        customWrapper = aiUsageCustomWidget.on-click;
      } ''
        test -f "${pkgs.gtk-layer-shell}/lib/libgtk-layer-shell.so"
        grep -qF "libgtk-layer-shell.so" "$wrapper"
        grep -qF "AI_USAGE_SCRIPT=" "$wrapper"
        grep -qF -- "--signal 12" "$customWrapper"
        export GI_TYPELIB_PATH="${popoverTypelibPath}"
        export LD_PRELOAD="${pkgs.gtk-layer-shell}/lib/libgtk-layer-shell.so"
        python3 -I - <<'EOF'
        import os
        import gi

        gi.require_version("Gtk", "3.0")
        gi.require_version("Gdk", "3.0")
        gi.require_version("GtkLayerShell", "0.1")
        gi.require_version("Pango", "1.0")
        from gi.repository import Gtk, GtkLayerShell, Pango

        errors = []
        provider = Gtk.CssProvider()
        provider.connect("parsing-error", lambda _p, _s, err: errors.append(err.message))
        provider.load_from_path(os.environ["css"])
        assert not errors, f"CSS parsing errors: {errors}"
        assert hasattr(GtkLayerShell, "init_for_window")
        assert hasattr(Pango, "EllipsizeMode")
        EOF
        touch $out
      '';
    tooltip-style = pkgs.runCommand "waybar-tooltip-style" {style = ../style.css;} ''
      rule=$(${pkgs.gnused}/bin/sed -n '/^tooltip {/,/^}/p' $style)
      for expected in 'background: #24283b' 'border: 1px solid #3b4261' 'border-radius: 8px' 'font-family: mononoki Nerd Font'; do
        grep -qF "$expected" <<<"$rule" || { echo "tooltip rule missing: $expected" >&2; exit 1; }
      done
      touch $out
    '';
  };
  assertions = {
    offByDefault = !fixture.config.modules.desktop.extensions.waybar.music.enable && !((bar fixture) ? mpris);
    widgetEnabled = builtins.elem "mpris" (bar enabled).modules-right;
    groupedWithAudio = lib.hasInfix "mpris wireplumber wireplumber#source" (lib.concatStringsSep " " (bar enabled).modules-right);
    audioLeadsRightGroup = lib.take 3 (bar enabled).modules-right == ["mpris" "wireplumber" "wireplumber#source"];
    absentFromLeft = !(builtins.elem "mpris" (bar enabled).modules-left);
    followsAllPlayers = mpris.player == "playerctld" && mpris.ignored-players == [];
    includesTrackMetadata = mpris.dynamic-order == ["artist" "title"];
    usesNativeControls = !(mpris ? on-click) && !(mpris ? on-click-middle) && !(mpris ? on-click-right);
    ownsPlayerctlDependency = hasPlayerctl enabled && !(hasPlayerctl fixture);
    configurable = (bar customized).mpris.player == "spotifyd" && (bar customized).mpris.ignored-players == ["firefox"] && (bar customized).mpris.max-length == 30;
    disablingMusicRemovesWidget = !((bar disabled) ? mpris) && !(builtins.elem "mpris" (bar disabled).modules-right) && !(hasPlayerctl disabled);
    disablingWaybarRemovesWidget = !noWaybar.config.programs.waybar.enable && !((bar noWaybar) ? mpris) && !(hasPlayerctl noWaybar);
    independentOfSpotifyd = !enabled.config.services.spotifyd.enable && mpris.player == "playerctld";
    enabledOnThisHost = flake.homeConfigurations."vince@v".config.modules.desktop.extensions.waybar.music.enable;
    niriHidesUnnamedEmptyWorkspaces = (bar fixture)."niri/workspaces".display-condition == "keep-named";
    niriIconsCoverConfiguredWorkspaces = lib.all (name: (bar fixture)."niri/workspaces".format-icons ? ${name}) (map toString (lib.range 1 10));
    niriHidesScratchpad = (bar fixture)."niri/workspaces".ignore-workspaces == ["scratchpad"];
    compactNetwork =
      !(lib.hasInfix "{essid}" network.format-wifi)
      && !(lib.hasInfix "{ipaddr}" network.format-ethernet)
      && !(lib.hasInfix "Disconnected" network.format-disconnected)
      && lib.hasInfix "{essid}" network.tooltip-format-wifi
      && lib.hasInfix "{ipaddr}" network.tooltip-format-ethernet;
    compactAudioMuted = !(lib.hasInfix "Muted" wireplumber.format-muted);
    stylesheetInstalled = lib.hasInfix "tooltip {" (builtins.readFile ../style.css) && enabled.config.programs.waybar.style == ../style.css;
    compactMusicDefault = mpris.max-length == 30;
    aiUsageOffByDefault = !fixture.config.modules.desktop.extensions.waybar.aiUsage.enable && !((bar fixture) ? "custom/ai-usage");
    aiUsageWidgetEnabled = builtins.elem "custom/ai-usage" (bar aiUsageEnabled).modules-right;
    aiUsageLeftClickOpensPopover = lib.hasInfix "waybar-ai-usage-popover" aiUsageWidget.on-click && !(lib.hasInfix "tokscale" aiUsageWidget.on-click);
    aiUsageRightClickRefreshes = lib.hasInfix "-RTMIN+10 waybar" aiUsageWidget.on-click-right;
    aiUsageCustomSignal = aiUsageCustomWidget.signal == 12 && lib.hasInfix "-RTMIN+12 waybar" aiUsageCustomWidget.on-click-right;
    aiUsageDisabledRemovesWidget = !((bar aiUsageDisabled) ? "custom/ai-usage") && !(builtins.elem "custom/ai-usage" (bar aiUsageDisabled).modules-right);
    aiUsageDisablingWaybarRemovesWidget = !aiUsageNoWaybar.config.programs.waybar.enable && !((bar aiUsageNoWaybar) ? "custom/ai-usage");
    aiUsageEnabledOnHost = flake.homeConfigurations."vince@v".config.modules.desktop.extensions.waybar.aiUsage.enable;
  };
}
