{pkgs}: let
  python = pkgs.python3.withPackages (ps: [ps.tree-sitter]);
  grammar = "${pkgs.tree-sitter-grammars.tree-sitter-nix}/parser";
  checker = pkgs.writeShellScript "module-independence-check" ''
    export TREE_SITTER_NIX_GRAMMAR="${grammar}"
    exec ${python}/bin/python3 ${./module-independence.py} "$@"
  '';
in {
  enable = true;
  name = "module-independence";
  description = "Check Home Manager modules for implicit generated-file reads and undeclared cross-module config reads";
  files = "^home/modules/modules/.*\\.nix$";
  excludes = ["(^|/)tests/"];
  types = ["file"];
  entry = toString checker;
}
