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
  bar = home: home.config.programs.waybar.settings.mainBar or {};
  hasPlayerctl = home: lib.any (package: lib.getName package == "playerctl") home.config.home.packages;
  inherit (bar enabled) mpris network wireplumber;
in {
  systems = lib.platforms.linux;
  checks.ai-usage-render =
    pkgs.runCommand "waybar-ai-usage-render" {
      nativeBuildInputs = [pkgs.python3];
      script = ../ai-usage.py;
      tests = ./test_ai_usage.py;
    } ''
      AI_USAGE_SCRIPT=$script python3 -I $tests
      touch $out
    '';
  checks.tooltip-style = pkgs.runCommand "waybar-tooltip-style" {style = ../style.css;} ''
    rule=$(${pkgs.gnused}/bin/sed -n '/^tooltip {/,/^}/p' $style)
    for expected in 'background: #24283b' 'border: 1px solid #3b4261' 'border-radius: 8px' 'font-family: mononoki Nerd Font'; do
      grep -qF "$expected" <<<"$rule" || { echo "tooltip rule missing: $expected" >&2; exit 1; }
    done
    touch $out
  '';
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
    compactNetwork =
      !(lib.hasInfix "{essid}" network.format-wifi)
      && !(lib.hasInfix "{ipaddr}" network.format-ethernet)
      && !(lib.hasInfix "Disconnected" network.format-disconnected)
      && lib.hasInfix "{essid}" network.tooltip-format-wifi
      && lib.hasInfix "{ipaddr}" network.tooltip-format-ethernet;
    compactAudioMuted = !(lib.hasInfix "Muted" wireplumber.format-muted);
    stylesheetInstalled = lib.hasInfix "tooltip {" (builtins.readFile ../style.css) && enabled.config.programs.waybar.style == ../style.css;
    compactMusicDefault = mpris.max-length == 30;
  };
}
