{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.sequential-thinking;
in {
  options.modules.ai.mcp.sequential-thinking = {
    enable = mkEnableOption "sequential-thinking mcp server";

    package = mkPackageOption my-packages "mcp-server-sequential-thinking" {};
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.sequential-thinking = {
        command = getExe cfg.package;
      };

      ai.agents = {
        antigravity.mcpServers.sequential-thinking = {
          command = getExe cfg.package;
          args = [];
        };

        codex.mcpServers.sequential-thinking = {
          command = getExe cfg.package;
          args = [];
        };

        claude-code.mcpServers.sequential-thinking = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
        };

        pi.mcpServers.sequential-thinking = {
          command = getExe cfg.package;
          args = [];
          enabled = true;
        };

        zaly.mcpServers.sequential-thinking = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = true;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.sequential-thinking = {
      enabled = true;
      type = "local";
      command = [(getExe cfg.package)];
    };
  };
}
