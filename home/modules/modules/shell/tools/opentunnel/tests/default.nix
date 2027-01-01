{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "opentunnel";
    module = ../default.nix;
    optionPath = ["modules" "shell" "tools" "opentunnel"];
  };
  package = flake.packages.${system}.opentunnel;
  host =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "vince@dev-mac"
    else "vince@v";
  cfg = flake.homeConfigurations.${host}.config;
  enabledOnHost = host == "vince@v";
in {
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    installedOnlyOnV = (lib.elem package cfg.home.packages) == enabledOnHost;
    enabledOnlyOnV = cfg.modules.shell.tools.opentunnel.enable == enabledOnHost;
  };

  checks.cli = pkgs.runCommand "opentunnel-cli-check" {nativeBuildInputs = [package];} ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state"
    mkdir "$HOME"
    test "$(opentunnel --version)" = "opentunnel ${package.version}"
    opentunnel --help | grep -F 'Manage subdomain routes'
    test -z "$(ls -A "$HOME")"
    touch "$out"
  '';
}
