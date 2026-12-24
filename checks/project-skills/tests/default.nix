{
  flake,
  pkgs,
  lib,
  ...
}: let
  skills = flake.outPath + "/.agents/skills";

  # Option names a skill mentions, cut before the first <placeholder>.
  mentioned = lib.unique (lib.concatMap (skill: let
    text = builtins.readFile "${skills}/${skill}/SKILL.md";
    matches = builtins.filter builtins.isList (builtins.split "[^a-zA-Z0-9_./-]((modules|roles)\\.[a-zA-Z0-9_.<>-]+)" text);
    stem = name: let
      parts = lib.splitString "." name;
      literal = lib.sublist 0 (lib.lists.findFirstIndex (p: p == "" || lib.hasInfix "<" p) (builtins.length parts) parts) parts;
    in
      lib.concatStringsSep "." literal;
  in
    map (m: stem (builtins.head m)) matches) (builtins.attrNames (builtins.readDir skills)));

  optionSets = [
    flake.homeConfigurations."vince@v".options
    flake.nixosConfigurations.falcon.options
  ];
  exists = name: lib.any (lib.hasAttrByPath (lib.splitString "." name)) optionSets;
  unknown = builtins.filter (name: !exists name) mentioned;
in {
  systems = ["x86_64-linux"];

  assertions = {
    skillsMentionOptions = mentioned != [];
    skillOptionsExist =
      unknown == [] || throw "skills name options that do not exist: ${toString unknown}";
  };

  checks = {
    unit = pkgs.runCommand "project-skills-unit" {nativeBuildInputs = [pkgs.python3];} ''
      CHECKER=${../../project-skills.py} PYTHONDONTWRITEBYTECODE=1 \
        python3 ${./test_project_skills.py} -v
      touch $out
    '';
    repository = pkgs.runCommand "project-skills-repository" {nativeBuildInputs = [pkgs.python3];} ''
      python3 ${../../project-skills.py} --root ${flake.outPath}
      touch $out
    '';
  };
}
