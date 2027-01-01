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

  independence =
    (import (flake + "/checks/module-independence-eval.nix") {inherit flake system;}).checkModule
    {
      name = "desktop/extensions/switchblade";
      inherit module;
      optionPath = ["modules" "desktop" "extensions" "switchblade"];
      explicitDeps = [niri];
    };

  evaluate = enable:
    (homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [
        module
        niri
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
          modules.desktop.extensions.switchblade = {
            inherit enable;
            settings."clipboard.enabled" = false;
          };
        }
      ];
    }).config;

  enabled = evaluate true;
  disabled = evaluate false;
  binds = cfg: cfg.modules.desktop.window-managers.niri.keybindings;
  service = enabled.systemd.user.services.switchblade;
  package = flake.packages.${system}.switchblade;
  entryExec = cfg: name: cfg.xdg.desktopEntries.${name}.exec or null;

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
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok;

    enabled-on-vince-v = flake.homeConfigurations."vince@v".config.modules.desktop.extensions.switchblade.enable;

    trial-disables-capture-and-network = let
      inherit (flake.homeConfigurations."vince@v".config.modules.desktop.extensions.switchblade) settings;
    in
      lib.all (key: settings.${key} or true == false) [
        "auto_updates"
        "clipboard.enabled"
        "clipboard.link_previews"
        "opencode.enabled"
        "search.clipboard"
      ];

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
    enabled-applies-settings-before-start =
      service.Service.ExecStartPre
      == [(lib.escapeShellArgs [(lib.getExe package) "config" "set" "clipboard.enabled" "false"])];
    enabled-follows-graphical-session =
      service.Install.WantedBy
      == ["graphical-session.target"]
      && service.Unit.PartOf == ["graphical-session.target"];
    enabled-binds-toggle =
      (binds enabled)."Mod+Alt+Space".action.spawn
      == [(lib.getExe package) "--toggle"];
    enabled-binds-search-files =
      (binds enabled)."Mod+Alt+F".action.spawn
      == [(lib.getExe package) "switchblade://command/search_files"];
  };

  # The derivation's versionCheckHook runs the patched binary.
  checks.package = package;

  checks.quick-answers =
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
}
