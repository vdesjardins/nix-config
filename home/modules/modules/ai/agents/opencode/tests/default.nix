{
  flake,
  lib,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withExtra = extend {
    modules.ai.agents.opencode.mcpServers.sample = {
      type = "local";
      command = ["sample"];
    };
  };
  withoutOpenCode = extend {
    modules.ai.agents.opencode.enable = lib.mkForce false;
    modules.ai.agents.opencode.mcpServers.sample = {
      type = "local";
      command = ["sample"];
    };
  };
  mcp = c: c.programs.opencode.settings.mcp or {};
in {
  systems = ["x86_64-linux"];
  assertions = {
    registeredServersForwarded = (mcp withExtra) ? sample && (mcp withExtra).sample.command == ["sample"];
    forwardedMatchesOption = mcp cfg == cfg.modules.ai.agents.opencode.mcpServers;
    disablingOpenCodeDropsServers = !((mcp withoutOpenCode) ? sample);
  };
}
