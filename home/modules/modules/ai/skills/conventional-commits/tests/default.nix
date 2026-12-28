{
  flake,
  pkgs,
  system,
  ...
}: let
  registry = ../../../registry;
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  targets = {
    modules.ai.registry.targets = {
      file-links = {
        base = "home";
        root = "file-links";
      };
      directory-link = {
        base = "home";
        root = "directory-link";
        directoryLinks = true;
      };
    };
  };
  independence = harness.checkModule {
    name = "conventional-commits";
    module = ../default.nix;
    optionPath = ["modules" "ai" "skills" "conventional-commits"];
    explicitDeps = [registry targets];
  };
  home = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      registry
      targets
      ../default.nix
      {
        home = {
          username = "test";
          homeDirectory =
            if pkgs.stdenv.hostPlatform.isDarwin
            then "/Users/test"
            else "/home/test";
          stateVersion = "24.11";
        };
        modules.ai.skills.conventional-commits.enable = true;
      }
    ];
  };
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions.independent = independence.ok || throw (builtins.toJSON independence);

  checks.validator = pkgs.runCommand "conventional-commits-validator" {nativeBuildInputs = [pkgs.python3];} ''
    export PYTHONDONTWRITEBYTECODE=1
    cp -r ${../scripts} "$TMPDIR/scripts"
    test -f "$TMPDIR/scripts/validate_commit_msg.py" && ! test -L "$TMPDIR/scripts/validate_commit_msg.py"

    fileLinks=${home.config.home-files}/file-links/conventional-commits
    directoryLink=${home.config.home-files}/directory-link/conventional-commits
    test -d "$fileLinks" && ! test -L "$fileLinks"
    test -L "$fileLinks/SKILL.md"
    test -L "$fileLinks/scripts/validate_commit_msg.py"
    test -L "$directoryLink"
    for skill in "$fileLinks" "$directoryLink"; do
      grep -Fq 'python3 scripts/validate_commit_msg.py' "$skill/SKILL.md"
      test ! -e "$skill/tests"
    done

    for scripts in "$TMPDIR/scripts" "$fileLinks/scripts" "$directoryLink/scripts"; do
      VALIDATOR_SCRIPT="$scripts/validate_commit_msg.py" \
        python3 -m unittest discover -s ${./.} -v
    done
    touch "$out"
  '';
}
