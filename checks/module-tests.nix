{lib}: let
  # A suite is tests/default.nix. Stop at that directory so helper modules and
  # fixture suites are not accidentally registered as real repository checks.
  discover = root: let
    walk = relative: directory:
      lib.concatLists (lib.mapAttrsToList (name: kind: let
          path = directory + "/${name}";
          next =
            if relative == ""
            then name
            else "${relative}/${name}";
        in
          if kind != "directory" || lib.hasPrefix "." name || name == "node_modules"
          then []
          else if name == "tests" && builtins.pathExists (path + "/default.nix")
          then [
            {
              inherit relative;
              file = path + "/default.nix";
            }
          ]
          else walk next path)
        (builtins.readDir directory));
  in
    walk "" root;

  mkChecks = {
    root,
    flake,
    pkgs,
    system,
  }: let
    suites = map (entry:
      entry
      // {
        name = "module-${
          if entry.relative == ""
          then "root"
          else lib.replaceStrings ["/"] ["-"] entry.relative
        }";
        spec = import entry.file {inherit flake pkgs system lib;};
      }) (discover root);
    names = map (suite: suite.name) suites;
    supported = builtins.filter (suite: builtins.elem system (suite.spec.systems or [system])) suites;
    checks =
      lib.foldl' (result: suite: let
        assertions = suite.spec.assertions or {};
        extraChecks = suite.spec.checks or {};
        failures = lib.attrNames (lib.filterAttrs (_: passed: passed != true) assertions);
        assertionCheck =
          assert lib.assertMsg (lib.all builtins.isBool (lib.attrValues assertions)) "${suite.name}: assertions must be booleans";
          assert lib.assertMsg (failures == []) "${suite.name}: failed assertions: ${lib.concatStringsSep ", " failures}";
            pkgs.writeText "${suite.name}-assertions.json" (builtins.toJSON assertions);
        unknown = builtins.filter (key: !(builtins.elem key ["systems" "assertions" "checks"])) (lib.attrNames suite.spec);
      in
        assert lib.assertMsg (unknown == []) "${suite.name}: unknown suite fields: ${lib.concatStringsSep ", " unknown}";
        assert lib.assertMsg (assertions != {} || extraChecks != {}) "${suite.name}: empty test suite";
        assert lib.assertMsg (lib.all lib.isDerivation (lib.attrValues extraChecks)) "${suite.name}: checks must be derivations";
          result
          // lib.optionalAttrs (assertions != {}) {"${suite.name}-assertions" = assertionCheck;}
          // lib.mapAttrs' (name: value: lib.nameValuePair "${suite.name}-check-${name}" value) extraChecks)
      {}
      supported;
  in
    assert lib.assertMsg (builtins.length names == builtins.length (lib.unique names)) "Module test suite names collide after path normalization";
      checks
      // {
        module-tests = pkgs.linkFarm "module-tests" (lib.mapAttrsToList (name: path: {inherit name path;}) checks);
      };
in {
  inherit discover mkChecks;
}
