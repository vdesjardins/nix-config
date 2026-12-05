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
  cfg =
    (home.extendModules {
      modules = [
        {
          # Exercise every adapter even when the integration fixture normally has
          # some agents disabled. This does not change the real user's config.
          modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "kiro" "github-copilot-cli" "opencode"] (_: {enable = lib.mkForce true;});
        }
      ];
    }).config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  disabled = extend {modules.ai.mcp.browse.enable = lib.mkForce false;};
  noAgents = extend {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "kiro" "github-copilot-cli" "opencode"] (_: {enable = lib.mkForce false;});
  };
  entries = c: {
    pi = c.modules.ai.agents.pi.mcpServers;
    claude = c.modules.ai.agents.claude-code.mcpServers;
    codex = c.modules.ai.agents.codex.mcpServers;
    antigravity = c.modules.ai.agents.antigravity.mcpServers;
    kiro = c.modules.ai.agents.kiro.settings.mcpServers;
    copilot = c.modules.ai.agents.github-copilot-cli.settings.mcpServers;
    opencode = c.programs.opencode.settings.mcp.servers or {};
  };
  servers = entries cfg;
  absent = c: lib.all (server: !(server ? browse)) (lib.attrValues (entries c));
  command = lib.getExe cfg.modules.ai.mcp.browse.package;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    roleEnabled = cfg.modules.ai.mcp.browse.enable;
    allSevenAgentsWired = lib.all (server: server ? browse) (lib.attrValues servers);
    commonStdioCommand = lib.all (name: servers.${name}.browse.command == command && servers.${name}.browse.args == ["mcp"]) ["pi" "claude" "codex" "antigravity" "kiro" "copilot"];
    openCodeV2Schema = servers.opencode.browse.command == [command "mcp"] && servers.opencode.browse.type == "local" && !servers.opencode.browse.disabled;
    nativeEnableFlags = servers.pi.browse.enabled && servers.claude.browse.enabled && servers.codex.browse.enabled && !servers.antigravity.browse.disabled && !servers.kiro.browse.disabled;
    nativeTransportTypes = servers.claude.browse.type == "stdio" && servers.copilot.browse.type == "local";
    copilotNativeConfigPath = (builtins.fromJSON (builtins.unsafeDiscardStringContext cfg.home.file.".copilot/mcp-config.json".text)).mcpServers.browse.command == command && !(cfg.xdg.configFile ? ".copilot/mcp-config.json");
    moduleDisablesCleanly = absent disabled;
    agentGuardsWork = absent noAgents;
    unrelatedServerSurvives = disabled.modules.ai.agents.pi.mcpServers ? context7;
  };
  checks.mcp =
    pkgs.runCommand "browse-mcp-handshake" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      python ${./test-mcp.py} ${command} ${cfg.modules.ai.mcp.browse.package.version}
      touch $out
    '';
}
