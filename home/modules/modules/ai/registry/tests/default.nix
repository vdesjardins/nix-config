{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  # Home Manager throws when any assertion fails, hiding the messages these
  # tests inspect, so module behavior is evaluated against a stub of the
  # options it touches. The real-Home-Manager evaluation is used for output.
  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.raw;
        default = [];
      };
      home.homeDirectory = lib.mkOption {type = lib.types.str;};
      home.file = lib.mkOption {
        type = lib.types.attrsOf lib.types.raw;
        default = {};
      };
      xdg.configHome = lib.mkOption {type = lib.types.str;};
      xdg.configFile = lib.mkOption {
        type = lib.types.attrsOf lib.types.raw;
        default = {};
      };
    };
    config = {
      home.homeDirectory = "/home/test";
      xdg.configHome = "/home/test/.config";
    };
  };
  evaluate = extra:
    (lib.evalModules {modules = [stub ../. extra];}).config;
  realHome = extra:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs.my-packages = flake.packages.${system};
      modules = [
        ../.
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
        }
        extra
      ];
    }).config;

  dirSkill = pkgs.writeTextDir "SKILL.md" "dir skill";
  fileSkill = pkgs.writeText "skill.md" "file skill";

  homeTarget.modules.ai.registry.targets.claude = {
    base = "home";
    root = ".claude/skills";
  };
  xdgTarget.modules.ai.registry.targets.opencode = {
    base = "xdgConfig";
    root = "opencode/skills";
  };
  skillA.modules.ai.registry.skills.alpha.source = dirSkill;
  skillB.modules.ai.registry.skills.beta = {
    layout = "file";
    source = fileSkill;
  };
  skillRec.modules.ai.registry.skills.gamma = {
    source = dirSkill;
    recursive = true;
  };

  failures = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
  installed = c: lib.attrNames c.home.file;
  installedXdg = c: lib.attrNames c.xdg.configFile;
  noSkills = c: lib.filter (n: lib.hasInfix "skills/" n) (installed c ++ installedXdg c);

  empty = evaluate {};
  targetsOnly = evaluate homeTarget;
  skillsOnly = evaluate skillA;
  composed = evaluate {
    imports = [homeTarget xdgTarget skillA skillB skillRec];
  };
  disabled = evaluate {
    imports = [homeTarget skillA {modules.ai.registry.enable = false;}];
  };
  # Two independent providers composing into one target.
  twoProviders = evaluate {imports = [homeTarget skillA skillB];};

  equivalent = evaluate {
    imports = [
      homeTarget
      skillA
      {
        modules.ai.registry.targets = {
          alias = {
            base = "home";
            root = ".claude/skills";
          };
          viaXdg = {
            base = "xdgConfig";
            root = "../skills";
          };
        };
      }
    ];
  };
  homeVsXdg = evaluate {
    imports = [
      skillA
      {
        modules.ai.registry.targets = {
          a = {
            base = "home";
            root = ".config/shared";
          };
          b = {
            base = "xdgConfig";
            root = "shared";
          };
        };
        modules.ai.registry.skills.other = {
          name = "alpha";
          source = fileSkill;
        };
      }
    ];
  };
  conflicting = evaluate {
    imports = [
      homeTarget
      skillA
      {
        modules.ai.registry.skills.other = {
          name = "alpha";
          source = fileSkill;
        };
      }
    ];
  };
  fileVsDir = evaluate {
    imports = [
      homeTarget
      skillA
      {
        modules.ai.registry.skills.other = {
          name = "alpha";
          layout = "file";
          source = fileSkill;
        };
      }
    ];
  };
  invalidRoot = evaluate {
    imports = [
      skillA
      {
        modules.ai.registry.targets = {
          absolute = {
            base = "home";
            root = "/etc/skills";
          };
          escape = {
            base = "home";
            root = "a/../../b";
          };
          trailing = {
            base = "home";
            root = "a/";
          };
          dot = {
            base = "xdgConfig";
            root = "./a";
          };
          empty = {
            base = "home";
            root = "";
          };
        };
      }
    ];
  };
  invalidName = evaluate {
    imports = [
      homeTarget
      {
        modules.ai.registry.skills = {
          nested = {
            name = "a/b";
            source = dirSkill;
          };
          parent = {
            name = "..";
            source = dirSkill;
          };
          badRec = {
            layout = "file";
            recursive = true;
            source = fileSkill;
          };
        };
      }
    ];
  };

  has = sub: msgs: lib.any (m: lib.hasInfix sub m) msgs;
in {
  systems = ["x86_64-linux"];

  assertions = {
    empty-emits-nothing = noSkills empty == [] && failures empty == [] && empty.modules.ai.registry.roots == {};
    targets-only-emits-nothing = noSkills targetsOnly == [] && failures targetsOnly == [];
    skills-only-emits-nothing = noSkills skillsOnly == [] && failures skillsOnly == [];
    disabled-emits-nothing = noSkills disabled == [] && disabled.modules.ai.registry.roots == {};

    independent-providers-compose = lib.all (n: builtins.elem n (installed twoProviders)) [
      ".claude/skills/alpha"
      ".claude/skills/beta/SKILL.md"
    ];
    all-targets-receive-all-skills =
      installed composed
      == [".claude/skills/alpha" ".claude/skills/beta/SKILL.md" ".claude/skills/gamma"]
      && installedXdg composed
      == ["opencode/skills/alpha" "opencode/skills/beta/SKILL.md" "opencode/skills/gamma"]
      && failures composed == [];
    recursive-flag-only-where-requested =
      composed.home.file.".claude/skills/gamma".recursive or false
      && !(composed.home.file.".claude/skills/alpha".recursive or false)
      && !(composed.home.file.".claude/skills/beta/SKILL.md".recursive or false);
    conflict-fails-real-home-manager =
      !(builtins.tryEval (builtins.attrNames
        (realHome {
          imports = [
            homeTarget
            skillA
            {
              modules.ai.registry.skills.other = {
                name = "alpha";
                source = fileSkill;
              };
            }
          ];
        }).home.file)).success
      && (builtins.tryEval (builtins.attrNames (realHome {imports = [homeTarget skillA];}).home.file)).success;
    roots-are-absolute =
      composed.modules.ai.registry.roots
      == {
        claude = "/home/test/.claude/skills";
        opencode = "/home/test/.config/opencode/skills";
      };

    equivalent-targets-install-once = let
      n = lib.length (lib.filter (x: x == ".claude/skills/alpha") (installed equivalent));
    in
      n == 1 && has "../skills" (failures equivalent);
    home-and-xdg-equivalence-conflicts = has "/home/test/.config/shared/alpha" (failures homeVsXdg) && has "`other`" (failures homeVsXdg);
    conflict-names-both-providers = has "`alpha`" (failures conflicting) && has "`other`" (failures conflicting);
    file-and-directory-layouts-conflict = has ".claude/skills/alpha" (failures fileVsDir);

    invalid-roots-rejected = lib.all (id: has "targets.${id}.root" (failures invalidRoot)) ["absolute" "escape" "trailing" "dot" "empty"];
    invalid-roots-emit-nothing = noSkills invalidRoot == [];
    invalid-names-rejected = has "skills.nested.name" (failures invalidName) && has "skills.parent.name" (failures invalidName) && has "skills.badRec.recursive" (failures invalidName);
  };

  checks.installed-layout = let
    home = realHome {
      imports = [homeTarget xdgTarget skillA skillB skillRec];
    };
  in
    pkgs.runCommand "registry-installed-layout" {} ''
      files=${home.home-files}
      for root in .claude/skills .config/opencode/skills; do
        grep -Fxq 'dir skill' "$files/$root/alpha/SKILL.md"
        grep -Fxq 'file skill' "$files/$root/beta/SKILL.md"
        grep -Fxq 'dir skill' "$files/$root/gamma/SKILL.md"
        test -d "$files/$root/beta" && ! test -L "$files/$root/beta"
        test -d "$files/$root/gamma" && ! test -L "$files/$root/gamma"
      done
      touch $out
    '';
}
