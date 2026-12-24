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
  extend = settings: (home.extendModules {modules = [settings];}).config;

  cfg = extend {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"] (_: {
      enable = lib.mkForce true;
    });
  };
  disabled = extend {modules.ai.mcp.rea.enable = lib.mkForce false;};
  noGhidra = extend {modules.ai.mcp.rea.ghidra.enable = lib.mkForce false;};

  hasPackage = c: builtins.any (p: lib.hasPrefix "rea-" (p.name or "")) c.home.packages;
  server = cfg.modules.ai.registry.mcpServers.rea;
  lazyAgents = ["pi" "claude-code" "codex" "antigravity"];
  eagerAgents = ["opencode" "zaly" "nixvim"];
  enabledFor = agent: (cfg.modules.ai.registry.resolveMcp agent).rea.enabled;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    roleEnabled = cfg.modules.ai.mcp.rea.enable;
    packageInstalled = hasPackage cfg;
    stdioServer = server.args == ["mcp"];
    lazyAgentsWired = lib.all enabledFor lazyAgents;
    eagerAgentsSkipped = !(lib.any enabledFor eagerAgents);
    moduleDisablesCleanly =
      !(hasPackage disabled)
      && !(disabled.modules.ai.registry.mcpServers ? rea);
    unrelatedServerSurvives = disabled.modules.ai.registry.mcpServers ? context7;
    ghidraIsOptional = hasPackage noGhidra && noGhidra.modules.ai.registry.mcpServers ? rea;
  };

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
