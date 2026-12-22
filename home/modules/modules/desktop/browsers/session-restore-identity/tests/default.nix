{
  flake,
  system,
  ...
}: let
  helper = flake.outPath + "/checks/module-independence-eval.nix";
  harness = import helper {inherit flake system;};
  result = harness.checkModule {
    name = "session-restore-identity";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "browsers" "session-restore-identity"];
    explicitDeps = [../../firefox/default.nix];
  };
in {
  systems = ["x86_64-linux"];

  assertions.independent = result.ok || throw (builtins.toJSON result);
}
