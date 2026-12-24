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
      home = {
        homeDirectory = lib.mkOption {type = lib.types.str;};
        activation = lib.mkOption {
          type = lib.types.attrsOf lib.types.raw;
          default = {};
        };
        file = lib.mkOption {
          type = lib.types.attrsOf lib.types.raw;
          default = {};
        };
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
  perFile = evaluate {
    imports = [homeTarget xdgTarget skillA skillB {modules.ai.registry.targets.claude.recursive = true;}];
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

  vinceWithThirdParty =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.ai.registry.targets = {
            third-party-home = {
              base = "home";
              root = ".third-party/skills";
            };
            third-party-xdg = {
              base = "xdgConfig";
              root = "third-party/skills";
            };
          };
        }
      ];
    }).config;

  darwinHome = flake.homeConfigurations."inf10906@FCV4TW0H2P";
  darwinCfg = darwinHome.config;
  darwinWithThirdParty =
    (darwinHome.extendModules {
      modules = [
        {
          modules.ai.registry.targets.third-party = {
            base = "home";
            root = ".third-party/skills";
          };
        }
      ];
    }).config;
in {
  systems = ["x86_64-linux"];

  assertions =
    {
      empty-emits-nothing = noSkills empty == [] && failures empty == [] && empty.modules.ai.registry.roots == {} && empty.home.activation == {};
      targets-only-emits-nothing = noSkills targetsOnly == [] && failures targetsOnly == [] && targetsOnly.home.activation == {};
      skills-only-emits-nothing = noSkills skillsOnly == [] && failures skillsOnly == [] && skillsOnly.home.activation == {};
      disabled-emits-nothing = noSkills disabled == [] && disabled.modules.ai.registry.roots == {} && disabled.home.activation == {};

      recursive-target-links-directory-skills-per-file =
        perFile.home.file.".claude/skills/alpha".recursive
        && !(perFile.home.file.".claude/skills/beta/SKILL.md" ? recursive)
        && !(perFile.xdg.configFile."opencode/skills/alpha" ? recursive);
      active-roots-and-recursive-slots-replace-store-links =
        composed.home.activation.registrySkillDirectories.before
        == ["checkLinkTargets"]
        && lib.hasInfix "/home/test/.claude/skills" composed.home.activation.registrySkillDirectories.data
        && lib.hasInfix "/home/test/.config/opencode/skills" composed.home.activation.registrySkillDirectories.data
        && !(lib.hasInfix "/home/test/.claude/skills/alpha" composed.home.activation.registrySkillDirectories.data)
        && perFile.home.activation.registrySkillDirectories.before == ["checkLinkTargets"]
        && lib.hasInfix "/home/test/.claude/skills" perFile.home.activation.registrySkillDirectories.data
        && lib.hasInfix "/home/test/.config/opencode/skills" perFile.home.activation.registrySkillDirectories.data
        && lib.hasInfix "/home/test/.claude/skills/alpha" perFile.home.activation.registrySkillDirectories.data
        && !(lib.hasInfix "/home/test/.claude/skills/beta" perFile.home.activation.registrySkillDirectories.data)
        && !(lib.hasInfix "/home/test/.config/opencode/skills/alpha" perFile.home.activation.registrySkillDirectories.data);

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

      synthetic-third-party-target-without-sibling-edits =
        vinceWithThirdParty.modules.ai.registry.roots.third-party-home
        == "/home/vince/.third-party/skills"
        && vinceWithThirdParty.modules.ai.registry.roots.third-party-xdg == "/home/vince/.config/third-party/skills"
        && lib.all (p: vinceWithThirdParty.home.file ? ${p}) [
          ".third-party/skills/flux"
          ".third-party/skills/dispatch"
          ".third-party/skills/beads/SKILL.md"
          ".third-party/skills/bro"
        ]
        && lib.all (p: vinceWithThirdParty.xdg.configFile ? ${p}) [
          "third-party/skills/flux"
          "third-party/skills/dispatch"
          "third-party/skills/beads/SKILL.md"
          "third-party/skills/bro"
        ];

      darwin-supported-layout =
        darwinCfg.modules.ai.registry.roots
        == {
          opencode = "/Users/inf10906/.config/opencode/skills";
          pi = "/Users/inf10906/.pi/agent/skills";
          zaly = "/Users/inf10906/.config/zaly/skills";
        }
        && darwinCfg.xdg.configFile ? "opencode/skills/flux"
        && darwinCfg.home.file ? ".pi/agent/skills/flux"
        && !(lib.any (lib.hasPrefix "opencode/skill/") (lib.attrNames darwinCfg.xdg.configFile))
        && !(lib.any (lib.hasPrefix ".claude/skills/") (lib.attrNames darwinCfg.home.file))
        && darwinWithThirdParty.modules.ai.registry.roots.third-party == "/Users/inf10906/.third-party/skills"
        && darwinWithThirdParty.home.file ? ".third-party/skills/flux";
    }
    // (import ./mcp.nix {inherit flake lib;}).assertions;

  checks = {
    installed-layout = let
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

    directory-link-migration = import ./migration.nix {inherit flake lib pkgs;};

    synthetic-third-party-providers = let
      home = realHome {
        imports = [
          ../../skills/flux
          ../../skills/dispatch
          ../../tools/beads
        ];
        modules.ai = {
          skills.flux.enable = true;
          skills.dispatch.enable = true;
          tools.beads.enable = true;
          registry.targets = {
            third-party-home = {
              base = "home";
              root = ".third-party/skills";
            };
            third-party-xdg = {
              base = "xdgConfig";
              root = "third-party/skills";
            };
          };
        };
      };
    in
      pkgs.runCommand "registry-synthetic-third-party-providers" {} ''
        files=${home.home-files}
        for root in .third-party/skills .config/third-party/skills; do
          test -L "$files/$root/flux"
          grep -Eq '^name: flux$' "$files/$root/flux/SKILL.md"

          test -d "$files/$root/dispatch" && ! test -L "$files/$root/dispatch"
          test -L "$files/$root/dispatch/SKILL.md"
          grep -Eq '^name: dispatch$' "$files/$root/dispatch/SKILL.md"

          test -d "$files/$root/beads" && ! test -L "$files/$root/beads"
          test -L "$files/$root/beads/SKILL.md"
          grep -Eq '^name: beads$' "$files/$root/beads/SKILL.md"
        done
        touch $out
      '';
  };
}
