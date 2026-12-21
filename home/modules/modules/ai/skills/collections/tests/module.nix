# Disable independence and agent targeting, on a home holding only the modules
# that take part so each variant stays cheap to evaluate.
{
  flake,
  pkgs,
  system,
}: let
  lib = flake.inputs.nixpkgs.lib;
  modules = ../../..;
  fixture = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inherit (flake) inputs;
      my-packages = flake.packages.${system};
    };
    modules =
      map (name: modules + "/${name}") [
        "registry"
        "agents/codex"
        "agents/opencode"
        "agents/pi"
        "tools/diagnose-crash"
        "skills/flux"
        "skills/collections"
        "../shell/nushell"
      ]
      ++ [
        {
          home = {
            username = "test";
            homeDirectory =
              if pkgs.stdenv.hostPlatform.isDarwin
              then "/Users/test"
              else "/home/test";
            stateVersion = "24.11";
          };
          modules.ai = {
            agents = {
              codex.enable = true;
              opencode.enable = true;
              pi.enable = true;
            };
            skills = {
              flux.enable = true;
              collections = {
                enable = true;
                selections.pstack = ["ketchup"];
              };
            };
          };
        }
      ];
  };
  extend = settings: (fixture.extendModules {modules = [settings];}).config;
  enabled = fixture.config;
  disabled = extend {modules.ai.skills.collections.enable = lib.mkForce false;};
  opencodeOnly = extend {
    modules.ai.agents = lib.genAttrs ["codex" "pi"] (_: {enable = lib.mkForce false;});
  };

  # Skill names installed under each agent's discovery root.
  installed = c: let
    under = root: files:
      lib.sort lib.lessThan (map (lib.removePrefix root)
        (builtins.filter (lib.hasPrefix root) (builtins.attrNames files)));
  in {
    codex = under ".agents/skills/" c.home.file;
    opencode = under "opencode/skills/" c.xdg.configFile;
    pi = under ".pi/agent/skills/" c.home.file;
  };
  everywhere = names: {
    codex = names;
    opencode = names;
    pi = names;
  };
in {
  assertions = {
    selectionInstalledWithCompanions = installed enabled == everywhere ["bro" "flux" "ketchup"];
    disablingKeepsUnrelatedSkills = installed disabled == everywhere ["flux"];
    disabledAgentsReceiveNothing =
      installed opencodeOnly
      == {
        codex = [];
        opencode = ["bro" "flux" "ketchup"];
        pi = [];
      };
  };

  # Follow the generation's links the way an agent's loader would.
  installedLayout = pkgs.runCommand "collection-installed-layout" {} ''
    files=${enabled.home-files}
    test -L "$files/.agents/skills/ketchup"
    for root in .agents/skills .config/opencode/skills .pi/agent/skills; do
      for name in bro ketchup; do
        grep -Fx "name: $name" "$files/$root/$name/SKILL.md"
      done
      grep -F '../bro/SKILL.md' "$files/$root/ketchup/SKILL.md"
      grep -Fx 'name: bro' "$(realpath "$files/$root/ketchup")/../bro/SKILL.md"
    done
    touch $out
  '';
}
