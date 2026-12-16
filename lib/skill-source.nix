{lib, ...}: let
  skillExcludedNames = [
    "default.nix"
    "package.nix"
    "tests"
  ];

  mkSkillSource = {
    path,
    name,
  }:
    builtins.path {
      inherit path name;
      filter = entryPath: _type: let
        rel = lib.removePrefix (toString path + "/") (toString entryPath);
      in
        !(lib.any (excluded: rel == excluded || lib.hasPrefix "${excluded}/" rel) skillExcludedNames);
    };
in {
  inherit skillExcludedNames mkSkillSource;
}
