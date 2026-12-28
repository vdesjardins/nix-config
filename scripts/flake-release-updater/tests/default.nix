{
  flake,
  pkgs,
  ...
}: let
  pythonEnv = pkgs.python3.withPackages (ps: [
    ps.google-re2
    ps.hypothesis
    ps.jsonschema
    ps.pytest
    ps.tree-sitter
  ]);
  nixGrammar = "${pkgs.tree-sitter-grammars.tree-sitter-nix}/parser";
in {
  checks.offline-suite =
    pkgs.runCommand "flake-release-updater-offline-suite" {
      nativeBuildInputs = [
        pythonEnv
        pkgs.git
        pkgs.nix
        pkgs.nushell
      ];
    } ''
      export HOME="$TMPDIR"
      export TREE_SITTER_NIX_GRAMMAR="${nixGrammar}"
      export FLAKE_RELEASE_UPDATER="${pythonEnv}/bin/python3"
      export PYTHONPATH="${flake}/scripts/flake-release-updater"

      pytest \
        --rootdir="${flake}/scripts/flake-release-updater" \
        -o cache_dir="$TMPDIR/pytest_cache" \
        -q \
        "${flake}/scripts/flake-release-updater/tests"

      touch "$out"
    '';
}
