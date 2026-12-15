{
  pkgs,
  system,
  lib,
  ...
}: let
  runner = import ../module-tests.nix {inherit lib;};
  nixfTidyHook = import ../nixf-tidy.nix {inherit lib pkgs;};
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
    nixfTidyHookEnabled = nixfTidyHook.enable && nixfTidyHook.name == "nixf-tidy";
  };
  checks = {
    fixture-script = valid.module-basic-check-script;
    nixf-tidy-hook = pkgs.runCommand "nixf-tidy-hook-test" {} ''
      cat > clean.nix <<'EOF'
      {x}: toString x
      EOF
      ${nixfTidyHook.entry} clean.nix

      cat > prelude-prefix.nix <<'EOF'
      {x}: builtins.toString x
      EOF
      if ${nixfTidyHook.entry} prelude-prefix.nix 2> prelude.err; then
        echo "Expected nixf-tidy hook to fail on prelude builtins. prefix" >&2
        exit 1
      fi
      grep -q "sema-primop-removed-prefix" prelude.err

      cat > unused-let.nix <<'EOF'
      let unused = 1; in 2
      EOF
      if ${nixfTidyHook.entry} unused-let.nix 2> unused.err; then
        echo "Expected nixf-tidy hook to fail on unused let binding" >&2
        exit 1
      fi
      grep -q "sema-unused-def-let" unused.err

      touch "$out"
    '';
  };
}
