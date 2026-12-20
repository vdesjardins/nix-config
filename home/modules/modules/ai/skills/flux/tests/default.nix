{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evaluate = {
    agent,
    skill,
    extra ? [],
  }:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        my-packages = flake.packages.${system};
        inherit (flake) inputs;
      };
      modules =
        [
          ../.
          ../../../agents/codex
          ../../../registry
          ({lib, ...}: {
            options.modules.ai.tools.diagnose-crash.agents = lib.mkOption {
              type = lib.types.attrsOf lib.types.raw;
              default = {};
            };
          })
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
            modules.ai.agents.codex.enable = agent;
            modules.ai.skills.flux.enable = skill;
          }
        ]
        ++ extra;
    }).config;

  both = evaluate {
    agent = true;
    skill = true;
  };
  agentOnly = evaluate {
    agent = true;
    skill = false;
  };
  skillOnly = evaluate {
    agent = false;
    skill = true;
  };
  neither = evaluate {
    agent = false;
    skill = false;
  };

  target = ".agents/skills/flux";
  legacy = [
    ".pi/agent/skills/flux"
  ];
  hasFile = c: c.home.file ? ${target};
in {
  systems = ["x86_64-linux"];
  assertions = {
    both-installs-codex-link = hasFile both;
    agent-only-installs-nothing = !(hasFile agentOnly) && agentOnly.modules.ai.registry.roots ? codex;
    skill-only-installs-nothing = !(hasFile skillOnly) && !(skillOnly.modules.ai.registry.roots ? codex);
    neither-installs-nothing = !(hasFile neither);
    disabling-skill-keeps-agent-files = agentOnly.home.file ? ".codex/nix-config.toml";
    disabling-agent-keeps-skill-links = lib.all (p: skillOnly.home.file ? ${p}) legacy && skillOnly.xdg.configFile ? "opencode/skill/flux";
    unrelated-legacy-links-unchanged = lib.all (p: both.home.file ? ${p}) legacy && both.xdg.configFile ? "opencode/skill/flux";
    skill-disable-removes-legacy-links = lib.all (p: !(agentOnly.home.file ? ${p})) legacy;
  };

  checks.installed-pilot = pkgs.runCommand "flux-pilot-installed" {} ''
    files=${both.home-files}
    test -L "$files/${target}"
    grep -Eq '^name: flux' "$files/${target}/SKILL.md"
    touch $out
  '';
}
