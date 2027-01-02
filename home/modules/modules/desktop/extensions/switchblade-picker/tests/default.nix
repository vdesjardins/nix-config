{
  flake,
  system,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  module = ../default.nix;
  switchbladeModule = ../../switchblade;
  niri = ../../../window-managers/niri;
  hyprland = ../../../window-managers/hyprland;
  switchblade = flake.packages.${system}.switchblade;
  helperPkg = flake.packages.${system}.switchblade-picker-helper;
  pluginPkg = flake.packages.${system}.switchblade-picker-plugin;

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/switchblade-picker";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "switchblade-picker"];
      explicitDeps = [switchbladeModule niri hyprland];
    };

  samplePicker = {
    title = "Sample Picker";
    placeholder = "Filter sample…";
    keywords = ["sample" "test"];
    listCommand = ["/bin/echo" "[]"];
    runCommand = ["/bin/true" "{id}"];
    niriKeybinding = {
      key = "Mod+Alt+P";
      title = "Sample Picker";
      category = "Applications";
      keywords = ["sample"];
    };
  };

  evaluateWith = {
    pickerCfg ? {},
    switchbladeEnable ? true,
  }:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        switchbladeModule
        niri
        hyprland
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions = {
            switchblade.enable = switchbladeEnable;
            switchblade-picker = pickerCfg;
          };
        }
      ];
    }).config;

  evaluate = pickerCfg: evaluateWith {inherit pickerCfg;};

  enabled = evaluate {
    enable = true;
    pickers.sample = samplePicker;
  };
  enabledTwoPickers = evaluate {
    enable = true;
    pickers = {
      sample = samplePicker;
      second =
        samplePicker
        // {
          title = "Second Picker";
          niriKeybinding = null;
        };
    };
  };
  enabledRuntimeOnlyChange = evaluate {
    enable = true;
    pickers.sample =
      samplePicker
      // {
        placeholder = "Changed placeholder…";
        listCommand = ["/bin/echo" "[{\"id\":\"1\",\"title\":\"One\"}]"];
      };
  };
  enabledNoSwitchblade = evaluateWith {
    pickerCfg = {
      enable = true;
      pickers.sample = samplePicker;
    };
    switchbladeEnable = false;
  };
  enabledEmpty = evaluate {
    enable = true;
    pickers = {};
  };
  disabledWithProvider = evaluate {
    enable = false;
    pickers.sample = samplePicker;
  };
  duplicateBind = evaluate {
    enable = true;
    pickers = {
      first = samplePicker;
      second = samplePicker;
    };
  };
  invalidName = evaluate {
    enable = true;
    pickers."Bad Name!" = samplePicker;
  };
  host = flake.homeConfigurations."vince@v".config;

  binds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  socketUnit = enabled.systemd.user.sockets.switchblade-picker;
  serviceUnit = enabled.systemd.user.services.switchblade-picker;
  failedAssertions = cfg: builtins.filter (a: !a.assertion) cfg.assertions;
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok;

    sdk-version-matches-switchblade =
      pluginPkg.passthru.switchbladeVersion == switchblade.version;

    disabled-by-default = !(evaluate {}).modules.desktop.extensions.switchblade-picker.enable;

    enabled-on-vince-v-with-pickers =
      host.modules.desktop.extensions.switchblade-picker.enable
      && (host.modules.desktop.extensions.switchblade-picker.pickers ? niri-windows)
      && (host.modules.desktop.extensions.switchblade-picker.pickers ? desktop-toggles);

    disabled-with-provider-removes-socket =
      !(disabledWithProvider.systemd.user.sockets ? switchblade-picker);
    disabled-with-provider-removes-service =
      !(disabledWithProvider.systemd.user.services ? switchblade-picker);
    disabled-with-provider-removes-activation =
      !(disabledWithProvider.home.activation ? switchbladePicker);
    disabled-with-provider-removes-keybinding =
      !(binds disabledWithProvider ? "Mod+Alt+P");

    enabled-has-no-failed-assertions = failedAssertions enabled == [];
    duplicate-niri-keybinding-triggers-assertion = !(builtins.tryEval duplicateBind.home.activationPackage).success;
    invalid-picker-name-triggers-assertion = !(builtins.tryEval invalidName.home.activationPackage).success;

    enabled-socket-listens-loopback =
      socketUnit.Socket.ListenStream == "127.0.0.1:47391"
      && socketUnit.Install.WantedBy == ["sockets.target" "default.target"];
    enabled-service-is-lazy-socket-activated =
      !(serviceUnit ? Install)
      && serviceUnit.Unit.Requires == ["switchblade-picker.socket"];
    enabled-binds-niri-command =
      (binds enabled)."Mod+Alt+P".action.spawn
      == [(lib.getExe switchblade) "run" "ext:picker/sample" "--reveal"];
    enabled-installs-activation = enabled.home.activation ? switchbladePicker;
    activation-runs-before-reload-systemd =
      builtins.elem "reloadSystemd" enabled.home.activation.switchbladePicker.before
      && builtins.elem "writeBoundary" enabled.home.activation.switchbladePicker.after;

    enabled-registers-switchblade-restart-triggers = let
      triggers = enabled.systemd.user.services.switchblade.Unit.X-Restart-Triggers;
    in
      builtins.length triggers == 2
      && lib.any (lib.hasSuffix "-switchblade.toml") triggers
      && lib.any (lib.hasSuffix "/plugin.wasm") triggers;
    adding-picker-changes-restart-triggers =
      enabledTwoPickers.systemd.user.services.switchblade.Unit.X-Restart-Triggers
      != enabled.systemd.user.services.switchblade.Unit.X-Restart-Triggers;
    runtime-only-change-keeps-restart-triggers-stable =
      enabledRuntimeOnlyChange.systemd.user.services.switchblade.Unit.X-Restart-Triggers
      == enabled.systemd.user.services.switchblade.Unit.X-Restart-Triggers;
    empty-pickers-clears-restart-triggers =
      enabledEmpty.systemd.user.services.switchblade.Unit.X-Restart-Triggers == [];
    disabled-picker-removes-restart-triggers =
      disabledWithProvider.systemd.user.services.switchblade.Unit.X-Restart-Triggers == [];
    disabled-switchblade-emits-no-service =
      !(enabledNoSwitchblade.systemd.user.services ? switchblade);
  };

  checks = {
    # Package derivations run Rust `cargo test` and Blood `blood test` in checkPhase.
    helper-package = helperPkg;
    plugin-package = pluginPkg;

    helper-runtime =
      pkgs.runCommand "switchblade-picker-helper-runtime" {
        nativeBuildInputs = [pkgs.python3];
      } ''
        python3 ${./test_helper.py} ${lib.getExe helperPkg}
        touch "$out"
      '';

    # Exercises the actual module-generated activation script (manifest, wasm, secrets, uninstall).
    plugin-validate =
      pkgs.runCommand "switchblade-picker-plugin-validate" {
        nativeBuildInputs = [switchblade pkgs.jq];
      } ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        run() { "$@"; }

        # 1. Run real enabled activation script.
        ${enabled.home.activation.switchbladePicker.data}

        test -f "$HOME/.config/switchblade/extensions/picker/switchblade.toml"
        test ! -L "$HOME/.config/switchblade/extensions/picker/switchblade.toml"
        test -f "$HOME/.config/switchblade/extensions/picker/plugin.wasm"
        test ! -L "$HOME/.config/switchblade/extensions/picker/plugin.wasm"
        test -f "$HOME/.config/switchblade/extensions/picker/.switchblade-picker-managed"

        test "$(stat -c '%a' "$HOME/.local/share/switchblade-picker/token")" = "600"
        test "$(stat -c '%a' "$HOME/.local/share/switchblade/plugin-picker.secrets")" = "600"

        switchblade ext validate "$HOME/.config/switchblade/extensions/picker"
        switchblade ext list --json | jq -e '
          any(.data.packs[]; .slug == "picker")
          and any(.data.commands[]; .key == "ext:picker/sample")
        '

        # 2. Transition to empty pickers removes managed plugin and secret store.
        ${enabledEmpty.home.activation.switchbladePicker.data}
        test ! -e "$HOME/.config/switchblade/extensions/picker"
        test ! -e "$HOME/.local/share/switchblade/plugin-picker.secrets"

        touch "$out"
      '';
  };
}
