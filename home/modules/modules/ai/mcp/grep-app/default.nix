{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.modules.ai.mcp.grep-app;
in {
  options.modules.ai.mcp.grep-app = {
    enable = mkEnableOption "grep-app mcp server";
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.grep-app = {
        url = "https://mcp.grep.app";
      };

      ai.agents = {
        antigravity.mcpServers.grep-app = {
          serverUrl = "https://mcp.grep.app";
        };

        codex.mcpServers.grep-app = {
          url = "https://mcp.grep.app";
        };

        claude-code.mcpServers.grep-app = {
          type = "http";
          url = "https://mcp.grep.app";
        };

        pi.mcpServers.grep-app = {
          url = "https://mcp.grep.app";
          enabled = true;
        };

        zaly.mcpServers.grep-app = {
          type = "http";
          url = "https://mcp.grep.app";
          enabled = true;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.grep-app = {
      type = "remote";
      url = "https://mcp.grep.app";
    };
  };
}
