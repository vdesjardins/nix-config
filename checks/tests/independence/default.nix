{
  flake,
  system,
  lib,
}: let
  inherit (import ../../module-independence-eval.nix {inherit flake system;}) checkModule;
  compliant = checkModule {
    name = "explicit dependency";
    module = ./compliant-explicit-dep.nix;
    optionPath = ["modules" "poc" "compliant-explicit-dep"];
    explicitDeps = [./mock-consumer.nix];
    extraProjection = cfg: {bindings = builtins.attrNames cfg.modules.poc.consumer.keybindings;};
  };
  leaking = checkModule {
    name = "unguarded package";
    module = ./bad-missing-enable-guard.nix;
    optionPath = ["modules" "poc" "bad-missing-enable-guard"];
  };
in {
  explicitDependencyIsIndependent = compliant.ok;
  diagnosesLeakedPackage = !leaking.ok && lib.any (v: v.rule == "NOOP_WHEN_DISABLED" && lib.hasInfix "hello" v.message) leaking.violations;
}
