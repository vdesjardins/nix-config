{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  agents = {
    antigravity = {
      module = ../../../agents/antigravity;
      root = "/home/test/.gemini/antigravity-cli/skills";
      homeTarget = ".gemini/antigravity-cli/skills/flux";
      xdgTarget = null;
      installed = ".gemini/antigravity-cli/skills/flux";
    };
    claude-code = {
      module = ../../../agents/claude-code;
      root = "/home/test/.claude/skills";
      homeTarget = ".claude/skills/flux";
      xdgTarget = null;
      installed = ".claude/skills/flux";
    };
    codex = {
      module = ../../../agents/codex;
      root = "/home/test/.agents/skills";
      homeTarget = ".agents/skills/flux";
      xdgTarget = null;
      installed = ".agents/skills/flux";
    };
    opencode = {
      module = ../../../agents/opencode;
      root = "/home/test/.config/opencode/skills";
      homeTarget = null;
      xdgTarget = "opencode/skills/flux";
      installed = ".config/opencode/skills/flux";
    };
    pi = {
      module = ../../../agents/pi;
      root = "/home/test/.pi/agent/skills";
      homeTarget = ".pi/agent/skills/flux";
      xdgTarget = null;
      installed = ".pi/agent/skills/flux";
    };
    zaly = {
      module = ../../../agents/zaly;
      root = "/home/test/.config/zaly/skills";
      homeTarget = null;
      xdgTarget = "zaly/skills/flux";
      installed = ".config/zaly/skills/flux";
    };
  };

  stubs = {lib, ...}: {
    options = {
      modules.ai.tools.diagnose-crash.agents = lib.mkOption {
        type = lib.types.attrsOf lib.types.raw;
        default = {};
      };
      modules.shell.nushell.globalAliases = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
      };
    };
  };

  evaluate = {
    agentModules,
    enabledAgents,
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
          ../../../registry
          stubs
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
            modules.ai.skills.flux.enable = skill;
            modules.ai.agents = lib.mapAttrs (_: enable: {inherit enable;}) enabledAgents;
          }
        ]
        ++ agentModules
        ++ extra;
    }).config;

  allAgentNames = lib.attrNames agents;
  allAgentModules = map (n: agents.${n}.module) allAgentNames;
  allEnabled = lib.genAttrs allAgentNames (_: true);

  both = evaluate {
    agentModules = [agents.codex.module];
    enabledAgents.codex = true;
    skill = true;
  };
  agentOnly = evaluate {
    agentModules = [agents.codex.module];
    enabledAgents.codex = true;
    skill = false;
  };
  skillOnly = evaluate {
    agentModules = [agents.codex.module];
    enabledAgents.codex = false;
    skill = true;
  };
  neither = evaluate {
    agentModules = [agents.codex.module];
    enabledAgents.codex = false;
    skill = false;
  };

  allAgents = evaluate {
    agentModules = allAgentModules;
    enabledAgents = allEnabled;
    skill = true;
  };
  without = name:
    evaluate {
      agentModules = allAgentModules;
      enabledAgents = allEnabled // {${name} = false;};
      skill = true;
    };
  partial = name:
    evaluate {
      agentModules = [agents.${name}.module];
      enabledAgents.${name} = true;
      skill = true;
    };

  hasLink = name: c: let
    spec = agents.${name};
  in
    if spec.homeTarget != null
    then c.home.file ? ${spec.homeTarget}
    else c.xdg.configFile ? ${spec.xdgTarget};

  hasLegacyLinks = c:
    (c.xdg.configFile ? "opencode/skill/flux")
    || (c.home.file ? ".codex/skills/flux");

  fullHome = flake.homeConfigurations."vince@v";
  fullCfg = fullHome.config;
  fullWithoutPi = (fullHome.extendModules {modules = [{modules.ai.agents.pi.enable = lib.mkForce false;}];}).config;
  fullWithoutOpenCode = (fullHome.extendModules {modules = [{modules.ai.agents.opencode.enable = lib.mkForce false;}];}).config;
in {
  systems = ["x86_64-linux"];
  assertions = {
    both-installs-codex-link = hasLink "codex" both && !(hasLegacyLinks both);
    agent-only-installs-nothing = !(hasLink "codex" agentOnly) && agentOnly.modules.ai.registry.roots ? codex;
    skill-only-installs-nothing =
      !(hasLink "codex" skillOnly)
      && !(skillOnly.modules.ai.registry.roots ? codex)
      && !(hasLink "pi" skillOnly)
      && !(hasLink "opencode" skillOnly)
      && !(hasLegacyLinks skillOnly);
    neither-installs-nothing = !(hasLink "codex" neither);
    disabling-skill-keeps-agent-files = agentOnly.home.file ? ".codex/nix-config.toml";

    all-agents-publish-only-intended-targets =
      allAgents.modules.ai.registry.roots
      == lib.mapAttrs (_: spec: spec.root) agents;

    all-agents-install-flux-without-legacy =
      lib.all (n: hasLink n allAgents) allAgentNames
      && !(hasLegacyLinks allAgents);

    disabling-pi-removes-only-pi = let
      c = without "pi";
    in
      !(c.modules.ai.registry.roots ? pi)
      && !(hasLink "pi" c)
      && lib.all (n: hasLink n c) (lib.remove "pi" allAgentNames);

    disabling-opencode-removes-only-opencode = let
      c = without "opencode";
    in
      !(c.modules.ai.registry.roots ? opencode)
      && !(hasLink "opencode" c)
      && !(hasLegacyLinks c)
      && lib.all (n: hasLink n c) (lib.remove "opencode" allAgentNames);

    disabling-claude-removes-only-claude = let
      c = without "claude-code";
    in
      !(c.modules.ai.registry.roots ? claude-code)
      && !(hasLink "claude-code" c)
      && lib.all (n: hasLink n c) (lib.remove "claude-code" allAgentNames);

    disabling-antigravity-removes-only-antigravity = let
      c = without "antigravity";
    in
      !(c.modules.ai.registry.roots ? antigravity)
      && !(hasLink "antigravity" c)
      && lib.all (n: hasLink n c) (lib.remove "antigravity" allAgentNames);

    partial-imports-publish-only-imported-agent =
      lib.all (name: let
        c = partial name;
      in
        c.modules.ai.registry.roots
        == {${name} = agents.${name}.root;}
        && hasLink name c
        && lib.all (other: !(hasLink other c)) (lib.remove name allAgentNames)
        && !(hasLegacyLinks c))
      allAgentNames;

    full-home-has-all-targets-and-no-legacy-flux =
      lib.attrNames fullCfg.modules.ai.registry.roots
      == allAgentNames
      && lib.all (n: hasLink n fullCfg) allAgentNames
      && !(hasLegacyLinks fullCfg)
      && !(fullWithoutPi.modules.ai.registry.roots ? pi)
      && !(hasLink "pi" fullWithoutPi)
      && !(fullWithoutOpenCode.modules.ai.registry.roots ? opencode)
      && !(hasLink "opencode" fullWithoutOpenCode)
      && !(hasLegacyLinks fullWithoutOpenCode);
  };

  checks.installed-all-agents = pkgs.runCommand "flux-all-agents-installed" {} ''
    files=${allAgents.home-files}
    for path in ${lib.concatMapStringsSep " " (n: agents.${n}.installed) allAgentNames}; do
      # Either one directory link, or (zaly) a real directory of file links.
      if [[ $path == .config/zaly/* ]]; then
        test -d "$files/$path" && ! test -L "$files/$path"
        test -L "$files/$path/SKILL.md"
      else
        test -L "$files/$path"
      fi
      grep -Eq '^name: flux' "$files/$path/SKILL.md"
    done
    test ! -e "$files/.config/opencode/skill/flux"
    test ! -e "$files/.codex/skills/flux"
    touch $out
  '';
}
