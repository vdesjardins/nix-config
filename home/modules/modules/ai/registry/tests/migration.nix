# Runs Home Manager's real collision check and linking over two generations,
# switching an installed target from directory links to per-file links.
{
  flake,
  lib,
  pkgs,
  ...
}: let
  # Activation scripts address the configured home, so it must be writable
  # inside the build sandbox.
  homeDirectory = "/build/home";

  generation = recursive: content:
    flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        ../.
        {
          home = {
            username = "test";
            inherit homeDirectory;
            stateVersion = "24.11";
          };
          modules.ai.registry = {
            targets.agent = {
              base = "home";
              root = "agent/skills";
              inherit recursive;
            };
            skills.alpha.source = pkgs.writeTextDir "SKILL.md" content;
          };
        }
      ];
    };

  old = generation false "old";
  # A changed skill is the case where keeping the directory link aborts.
  new = generation true "new";

  activate = gen: names:
    lib.concatMapStringsSep "\n" (name: gen.config.home.activation.${name}.data) names;

  script = previous: gen: steps:
    pkgs.writeShellScript "activate-links" ''
      set -eu -o pipefail
      ${gen.config.lib.bash.initHomeManagerLib}
      export VERBOSE_ARG="" VERBOSE_ECHO=true
      newGenPath=${gen.activationPackage}
      ${lib.optionalString (previous != null) "oldGenPath=${previous.activationPackage}"}
      ${activate gen steps}
    '';

  upstream = ["checkLinkTargets" "linkGeneration"];
  switch = ["registrySkillDirectories"] ++ upstream;
in
  pkgs.runCommand "registry-directory-link-migration" {nativeBuildInputs = [pkgs.gettext];} ''
    export HOME=${homeDirectory} USER=test
    root=$HOME/agent/skills
    slot=$root/alpha

    # 1. Switching a skill slot from a directory link to per-file links.
    mkdir -p "$HOME"
    ${script null old upstream}
    test -L "$slot"

    if ${script old new upstream}; then
      echo "expected Home Manager alone to fail on the stale directory link" >&2
      exit 1
    fi

    rm -rf "$HOME" && mkdir -p "$HOME"
    ${script null old upstream}
    ${script old new switch}
    test -d "$slot" && ! test -L "$slot"
    test -L "$slot/SKILL.md"
    grep -qx new "$slot/SKILL.md"

    # Idempotent, and a slot link the user made themselves is left alone.
    ${script new new switch}
    rm -rf "$slot" && mkdir "$HOME/mine" && ln -s "$HOME/mine" "$slot"
    ${script new new ["registrySkillDirectories"]}
    test "$(readlink "$slot")" = "$HOME/mine"

    # 2. A dangling /nix/store symlink at the skill root aborts Home Manager
    #    alone, and is replaced with a real directory by registrySkillDirectories.
    rm -rf "$HOME" && mkdir -p "$HOME/agent"
    ln -s "${builtins.storeDir}/00000000000000000000000000000000-home-manager-files/agent/skills" "$root"
    test -L "$root" && ! test -e "$root"

    if ${script null old upstream}; then
      echo "expected Home Manager alone to fail on a dangling symlink at the skill root" >&2
      exit 1
    fi

    ${script null old switch}
    test -d "$root" && ! test -L "$root"
    test -L "$slot"
    grep -qx old "$slot/SKILL.md"

    # 3. A live /nix/store symlink at the skill root is also replaced.
    rm -rf "$HOME" && mkdir -p "$HOME/agent"
    ln -s "${old.activationPackage}/home-files/agent/skills" "$root"
    test -L "$root" && test -d "$root"

    ${script null new switch}
    test -d "$root" && ! test -L "$root"
    test -d "$slot" && ! test -L "$slot"
    test -L "$slot/SKILL.md"
    grep -qx new "$slot/SKILL.md"

    # 4. A user-managed symlink at the skill root (outside /nix/store) is left untouched.
    rm -rf "$HOME" && mkdir -p "$HOME/agent" "$HOME/user-skills"
    printf 'keep\n' > "$HOME/user-skills/note.txt"
    ln -s "$HOME/user-skills" "$root"
    ${script null old ["registrySkillDirectories"]}
    test -L "$root"
    test "$(readlink "$root")" = "$HOME/user-skills"
    grep -qx keep "$HOME/user-skills/note.txt"

    touch $out
  ''
