{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.git;
in {
  options.modules.ai.mcp.git = {
    enable = mkEnableOption "git mcp server";

    package = mkPackageOption my-packages "mcp-server-git" {};
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.git = {
        command = getExe cfg.package;
      };

      ai.agents = {
        antigravity.mcpServers.git = {
          command = getExe cfg.package;
          args = [];
          disabled = true;
        };

        codex.mcpServers.git = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        claude-code.mcpServers.git = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        pi.mcpServers.git = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        zaly.mcpServers.git = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.git = {
      enabled = false;
      type = "local";
      command = [(getExe cfg.package)];
    };
  };
}
