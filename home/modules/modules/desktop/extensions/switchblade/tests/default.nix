{
  flake,
  system,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  module = ../default.nix;
  niri = ../../../window-managers/niri;
  hyprland = ../../../window-managers/hyprland;

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/switchblade";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "switchblade"];
      explicitDeps = [niri hyprland];
    };

  evaluate = switchblade:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        niri
        hyprland
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.switchblade = switchblade;
        }
      ];
    }).config;

  enabled = evaluate {enable = true;};
  disabled = evaluate {enable = false;};
  history = evaluate {
    enable = true;
    clipboardHistory.enable = true;
  };
  withTriggers = evaluate {
    enable = true;
    restartTriggers = ["trigger-b" "trigger-a" "trigger-b"];
  };
  host = flake.homeConfigurations."vince@v".config;
  url = "switchblade://mode/clipboard";
  binds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  service = enabled.systemd.user.services.switchblade;
  package = flake.packages.${system}.switchblade;
  entryExec = cfg: name: cfg.xdg.desktopEntries.${name}.exec or null;

  vService = host.systemd.user.services.switchblade.Service;
  drivePattern = "/home/vince/GoogleDrive/**";
  driveExclusion = lib.escapeShellArgs [
    (lib.getExe package)
    "config"
    "set"
    "search.file_ignore_patterns"
    (builtins.toJSON [drivePattern])
  ];

  # Expressions the calculator entry is expected to answer, as `copy_text`.
  answers = pkgs.writeText "switchblade-answers.json" (builtins.toJSON {
    "(3+4)*5/2" = "17.5";
    "2^10" = "1024";
    "15% of 80" = "12";
    "255 to hex" = "0xFF";
    "5 km to miles" = "3.1069";
    "100 F to C" = "37.7778";
    "1 week in hours" = "168";
  });

  applySettings = service.Service.ExecStartPre;
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok;

    enabled-on-vince-v = host.modules.desktop.extensions.switchblade.enable;
    vince-v-niri-key-opens-history =
      (binds host)."Mod+Shift+C".action.spawn == [(lib.getExe package) url];
    vince-v-hyprland-key-opens-history =
      host.modules.desktop.window-managers.hyprland.keybindings."SUPER + SHIFT + C".exec
      == "${lib.getExe package} ${url}";
    vince-v-drops-cliphist = !host.services.cliphist.enable;
    vince-v-encrypts-history = host.modules.desktop.extensions.switchblade.settings."clipboard.encrypt";

    history-records-copies = history.modules.desktop.extensions.switchblade.settings."clipboard.enabled";
    history-binds-key = (binds history)."Mod+Shift+C".action.spawn == [(lib.getExe package) url];
    history-off-leaves-key = !(binds enabled ? "Mod+Shift+C");

    vince-v-disables-network-and-ai = let
      inherit (flake.homeConfigurations."vince@v".config.modules.desktop.extensions.switchblade) settings;
    in
      lib.all (key: settings.${key} or true == false) [
        "auto_updates"
        "clipboard.link_previews"
        "opencode.enabled"
        "search.clipboard"
      ];

    v-excludes-google-drive-before-start = builtins.elem driveExclusion vService.ExecStartPre;

    disabled-removes-package = !(builtins.elem package disabled.home.packages);
    disabled-removes-service = !(disabled.systemd.user.services ? switchblade);
    disabled-removes-keybinding = !(binds disabled ? "Mod+Alt+Space");
    disabled-removes-search-files-keybinding = !(binds disabled ? "Mod+Alt+F");

    disabled-removes-calculator-entry = entryExec disabled "switchblade-calculator" == null;
    disabled-removes-emoji-entry = entryExec disabled "switchblade-emoji" == null;
    enabled-calculator-opens-root =
      entryExec enabled "switchblade-calculator" == "${lib.getExe package} switchblade://mode/root";
    enabled-emoji-opens-view =
      entryExec enabled "switchblade-emoji" == "${lib.getExe package} switchblade://mode/emoji";

    enabled-installs-package = builtins.elem package enabled.home.packages;
    enabled-starts-in-background = lib.hasSuffix "/bin/switchblade --background" (toString service.Service.ExecStart);
    enabled-bypasses-proxy-for-loopback =
      builtins.elem "NO_PROXY=127.0.0.1,localhost,::1" service.Service.Environment
      && builtins.elem "no_proxy=127.0.0.1,localhost,::1" service.Service.Environment;
    enabled-applies-settings-before-start =
      service.Service.ExecStartPre
      == [(lib.escapeShellArgs [(lib.getExe package) "config" "set" "clipboard.enabled" "false"])];
    enabled-follows-graphical-session =
      service.Install.WantedBy
      == ["graphical-session.target"]
      && service.Unit.PartOf == ["graphical-session.target"];
    enabled-default-has-no-restart-triggers = service.Unit.X-Restart-Triggers == [];
    restart-triggers-sorted-and-deduplicated =
      withTriggers.systemd.user.services.switchblade.Unit.X-Restart-Triggers
      == ["trigger-a" "trigger-b"];
    vince-v-restarts-on-picker-extension-change = let
      triggers = host.systemd.user.services.switchblade.Unit.X-Restart-Triggers;
    in
      builtins.length triggers == 2
      && lib.any (lib.hasSuffix "-switchblade.toml") triggers
      && lib.any (lib.hasSuffix "/plugin.wasm") triggers;
    enabled-trial-defaults =
      enabled.modules.desktop.extensions.switchblade.settings
      == {"clipboard.enabled" = false;};
    enabled-binds-toggle =
      (binds enabled)."Mod+Alt+Space".action.spawn
      == [(lib.getExe package) "--toggle"];
    enabled-binds-search-files =
      (binds enabled)."Mod+Alt+F".action.spawn
      == [(lib.getExe package) "switchblade://command/search_files"];
  };

  checks = {
    # The derivation's versionCheckHook runs the patched binary.
    inherit package;

    file-ignore-config =
      pkgs.runCommand "switchblade-file-ignore-config" {nativeBuildInputs = [package pkgs.jq];} ''
        export HOME="$TMPDIR" SWITCHBLADE_HOME="$TMPDIR/switchblade"
        ${driveExclusion} | jq -e '.ok == true'
        switchblade config get search.file_ignore_patterns |
          jq -e --arg pattern ${lib.escapeShellArg drivePattern} '.ok and (.data.value == [$pattern])'
        touch "$out"
      '';

    settings =
      pkgs.runCommand "switchblade-settings-test" {
        nativeBuildInputs = [pkgs.jq package];
      } ''
        export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run
        mkdir -p "$HOME" "$XDG_RUNTIME_DIR"

        expect() {
          actual=$(switchblade config get "$1" --json | jq -r '.data.value')
          [ "$actual" = "$2" ] || { echo "$1 is $actual, want $2"; exit 1; }
        }

        switchblade config set clipboard.enabled true
        ${lib.concatStringsSep "\n" applySettings}
        expect clipboard.enabled false
        touch "$out"
      '';
    quick-answers =
      pkgs.runCommand "switchblade-quick-answers" {nativeBuildInputs = [package pkgs.jq];} ''
        export HOME="$TMPDIR"
        jq -r 'keys[]' ${answers} | while IFS= read -r query; do
          want=$(jq -r --arg q "$query" '.[$q]' ${answers})
          got=$(switchblade search "$query" | jq -r '.data[0].copy_text')
          if [ "$got" != "$want" ]; then
            echo "$query: expected $want, got $got" >&2
            exit 1
          fi
        done
        touch "$out"
      '';
  };
}
