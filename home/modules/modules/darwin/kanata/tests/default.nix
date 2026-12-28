{
  flake,
  system,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  result = harness.checkModule {
    name = "darwin/kanata";
    module = ../default.nix;
    optionPath = ["modules" "darwin" "kanata"];
  };
  home = flake.homeConfigurations."vince@dev-mac".config;
in {
  systems = ["aarch64-darwin"];
  assertions = {
    independent = result.ok || throw (builtins.toJSON result);
    manualConfigInstalled = home.xdg.configFile."kanata/kanata.kbd".source == ../kanata.kbd;
    kanataInstalled = builtins.any (pkg: (pkg.pname or "") == "kanata") home.home.packages;
  };
}
