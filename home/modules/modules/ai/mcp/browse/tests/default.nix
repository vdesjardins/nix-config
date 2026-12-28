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
          modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"] (_: {enable = lib.mkForce true;});
        }
      ];
    }).config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  disabled = extend {modules.ai.mcp.browse.enable = lib.mkForce false;};
  noAgents = extend {
    modules.ai.agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"] (_: {enable = lib.mkForce false;});
  };
  entries = c: {
    pi = c.modules.ai.agents.pi.mcpServers;
    claude = c.modules.ai.agents.claude-code.mcpServers;
    codex = c.modules.ai.agents.codex.mcpServers;
    antigravity = c.modules.ai.agents.antigravity.mcpServers;
    opencode = c.programs.opencode.settings.mcp.servers or {};
    zaly = c.modules.ai.agents.zaly.mcpServers;
  };
  servers = entries cfg;
  absent = c: lib.all (server: !(server ? browse)) (lib.attrValues (entries c));
  command = lib.getExe cfg.modules.ai.mcp.browse.package;
  addon = c: lib.filter (e: e.package.addonId == "browse@anoma.ly") c.modules.desktop.browsers.firefox.extensions;
in {
  # WAITING(opencode-browse): re-enable aarch64-darwin once the headless firefox cargo test passes on darwin.
  systems = ["x86_64-linux"];
  assertions = {
    roleEnabled = cfg.modules.ai.mcp.browse.enable;
    allFiveAgentsWired = lib.all (server: server ? browse) (lib.attrValues servers);
    commonStdioCommand = lib.all (name: servers.${name}.browse.command == command && servers.${name}.browse.args == ["mcp"]) ["pi" "claude" "codex" "antigravity" "zaly"];
    openCodeV2Schema = servers.opencode.browse.command == [command "mcp"] && servers.opencode.browse.type == "local" && !servers.opencode.browse.disabled;
    nativeEnableFlags = servers.pi.browse.enabled && servers.claude.browse.enabled && servers.codex.browse.enabled && !servers.antigravity.browse.disabled && servers.zaly.browse.enabled;
    nativeTransportTypes = servers.claude.browse.type == "stdio" && servers.zaly.browse.type == "stdio";
    moduleDisablesCleanly = absent disabled;
    agentGuardsWork = absent noAgents;
    firefoxAddonMatchesCli = map (e: lib.getVersion e.package) (addon cfg) == [cfg.modules.ai.mcp.browse.package.version];
    firefoxAddonRemovedWhenDisabled = addon disabled == [];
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
