{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.memory-service;
in {
  options.modules.ai.mcp.memory-service = {
    enable = mkEnableOption "memory mcp server";

    package = mkPackageOption my-packages "mcp-memory-service" {};
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.memory_service = {
        command = getExe cfg.package;
        args = ["server"];
      };

      ai.agents = {
        antigravity.mcpServers.memory_service = {
          command = getExe cfg.package;
          args = ["server"];
        };

        codex.mcpServers.memory_service = {
          command = getExe cfg.package;
          args = ["server"];
        };

        claude-code.mcpServers.memory_service = {
          type = "stdio";
          command = getExe cfg.package;
          args = ["server"];
        };

        pi.mcpServers.memory_service = {
          command = getExe cfg.package;
          args = ["server"];
          enabled = true;
        };

        zaly.mcpServers.memory_service = {
          type = "stdio";
          command = getExe cfg.package;
          args = ["server"];
          enabled = true;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.memory_service = {
      enabled = true;
      type = "local";
      command = [(getExe cfg.package) "server"];
    };
  };
}
