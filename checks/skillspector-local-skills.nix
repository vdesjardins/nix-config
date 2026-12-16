{
  lib,
  pkgs,
  skillspector,
}: let
  inherit (import ../lib/skill-source.nix {inherit lib;}) skillExcludedNames;
in {
  enable = true;
  name = "skillspector-local-skills";
  description = "Run SkillSpector on modified local skills in the repository";
  files = "(^|/)(SKILL\\.md|(skills/[^/]+|packages/skill-[^/]+)/)";
  entry = lib.concatStringsSep " " [
    (lib.getExe pkgs.python3)
    (lib.escapeShellArg (toString ./skillspector-local-skills.py))
    "--scanner"
    (lib.escapeShellArg (lib.getExe skillspector))
    "--excluded"
    (lib.escapeShellArg (builtins.toJSON skillExcludedNames))
    "--"
  ];
}
