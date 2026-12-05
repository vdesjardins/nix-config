{
  pkgs,
  system,
  lib,
  ...
}: let
  runner = import ../module-tests.nix {inherit lib;};
  run = flake:
    runner.mkChecks {
      root = ./fixtures;
      inherit flake pkgs system;
    };
  valid = run {};
  rejects = flake: !(builtins.tryEval (builtins.deepSeq (run flake)."module-basic-assertions".drvPath true)).success;
in {
  assertions = {
    discoversOnlyEntrypoints = map (suite: suite.relative) (runner.discover ./fixtures) == ["basic" "skipped"];
    registersAssertions = builtins.hasAttr "module-basic-assertions" valid;
    registersScriptChecks = builtins.hasAttr "module-basic-check-script" valid;
    skipsUnsupportedSystems = !(builtins.hasAttr "module-skipped-assertions" valid);
    hasAggregate = builtins.hasAttr "module-tests" valid;
    rejectsFailedAssertions = rejects {failFixture = true;};
    rejectsNonBooleanAssertions = rejects {badType = true;};
  };
  checks.fixture-script = valid.module-basic-check-script;
}
