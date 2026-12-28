{
  flake,
  pkgs,
  system,
  lib,
}: let
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName};
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "rea";
    module = ../default.nix;
    optionPath = ["modules" "ai" "mcp" "rea"];
    explicitDeps = [(flake.outPath + "/home/modules/modules/ai/registry")];
    extraEnableConfig.modules.ai.mcp.rea.skills.enable = true;
    extraProjection = c: {
      servers = builtins.attrNames c.modules.ai.registry.mcpServers;
      skills = builtins.attrNames c.modules.ai.registry.skills;
    };
  };
  extend = settings: (home.extendModules {modules = [settings];}).config;

  cfg = extend {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"] (_: {
      enable = lib.mkForce true;
    });
  };
  disabled = extend {modules.ai.mcp.rea.enable = lib.mkForce false;};
  noSkill = extend {modules.ai.mcp.rea.skills.enable = lib.mkForce false;};
  noGhidra = extend {modules.ai.mcp.rea.ghidra.enable = lib.mkForce false;};

  hasPackage = c: builtins.any (p: lib.hasPrefix "rea-" (p.name or "")) c.home.packages;
  server = cfg.modules.ai.registry.mcpServers.rea;
  lazyAgents = ["pi" "claude-code" "codex" "antigravity"];
  eagerAgents = ["opencode" "zaly" "nixvim"];
  enabledFor = agent: (cfg.modules.ai.registry.resolveMcp agent).rea.enabled;
in {
  # WAITING(rea): re-enable aarch64-darwin once rea doctor and skillspector dependencies pass on darwin.
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    skillRegistered = cfg.modules.ai.registry.skills ? reverse-engineer-anything;
    skillsDisableIndependently =
      !(noSkill.modules.ai.registry.skills ? reverse-engineer-anything)
      && noSkill.modules.ai.registry.mcpServers ? rea;
    roleEnabled = cfg.modules.ai.mcp.rea.enable;
    packageInstalled = hasPackage cfg;
    stdioServer = server.args == ["mcp"];
    lazyAgentsWired = lib.all enabledFor lazyAgents;
    eagerAgentsSkipped = !(lib.any enabledFor eagerAgents);
    moduleDisablesCleanly =
      !(hasPackage disabled)
      && !(disabled.modules.ai.registry.mcpServers ? rea)
      && !(disabled.modules.ai.registry.skills ? reverse-engineer-anything);
    unrelatedServerSurvives = disabled.modules.ai.registry.mcpServers ? context7;
    ghidraIsOptional = hasPackage noGhidra && noGhidra.modules.ai.registry.mcpServers ? rea;
  };

  # Scans the skill as Home Manager installs it, through store symlinks.
  checks.skill = let
    report = lib.findFirst (p: (p.name or "") == "skillspector-report") (throw "no skillspector report") cfg.home.packages;
  in
    pkgs.runCommand "rea-skill-tests" {} ''
      grep -F 'reverse-engineer-anything' ${report}/share/skillspector/report.txt
      ! grep -F 'reverse-engineer-anything' ${report}/share/skillspector/report.txt | grep -F DO_NOT_INSTALL
      touch $out
    '';

  checks.runtime =
    pkgs.runCommand "rea-runtime-tests" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      ${server.command} --version
      # Exits non-zero unless the wrapped Ghidra and JDK are accepted.
      ${server.command} doctor --provider ghidra
      python3 ${./test-mcp.py} ${server.command} ${cfg.modules.ai.mcp.rea.package.version}
      touch $out
    '';
}
