{
  flake,
  pkgs,
  system,
  ...
}: let
  inherit (enabled.config.modules.shell.tools.gputaskman) package;
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  result = harness.checkModule {
    name = "gputaskman";
    module = ../default.nix;
    optionPath = ["modules" "shell" "tools" "gputaskman"];
  };
  enabled = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {inherit (flake) inputs;};
    modules = [
      ../default.nix
      {
        home = {
          username = "test";
          homeDirectory = "/home/test";
          stateVersion = "24.11";
        };
        modules.shell.tools.gputaskman.enable = true;
      }
    ];
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    independent = result.ok || throw (builtins.toJSON result);
    installs-package = builtins.elem package enabled.config.home.packages;
  };

  # The sandbox has no GPU: this covers startup, dependency imports and the offline subcommands.
  checks.smoke = pkgs.runCommand "gputaskman-smoke" {nativeBuildInputs = [package pkgs.jq];} ''
    export HOME=$TMPDIR
    gtm --version | grep -F ${package.version}
    gputaskman --list-gpus
    gtm --once --no-system
    gtm --json --no-system > snapshot.json
    jq -e '.adapter == null and .processes == []' snapshot.json > /dev/null
    gtm diff snapshot.json snapshot.json --json | jq -e . > /dev/null
    touch $out
  '';
}
