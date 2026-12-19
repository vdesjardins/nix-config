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

  # Pins interpreters of bundled scripts to store paths so the skill does not
  # depend on python3 being on the agent's PATH.
  patchSkillScripts = {
    pkgs,
    name,
    source,
  }:
    pkgs.runCommand name {nativeBuildInputs = [pkgs.python3];} ''
      cp -r ${source} $out
      chmod -R u+w $out
      patchShebangs $out/scripts
    '';
in {
  inherit skillExcludedNames mkSkillSource patchSkillScripts;
}
