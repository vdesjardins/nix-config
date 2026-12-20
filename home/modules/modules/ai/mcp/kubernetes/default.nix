{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.kubernetes;
in {
  options.modules.ai.mcp.kubernetes = {
    enable = mkEnableOption "kubernetes mcp server";

    package = mkPackageOption my-packages "mcp-server-kubernetes" {};
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.kubernetes = {
        command = getExe cfg.package;
      };

      ai.agents = {
        antigravity.mcpServers.kubernetes = {
          command = getExe cfg.package;
          args = [];
          disabled = true;
        };

        codex.mcpServers.kubernetes = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        claude-code.mcpServers.kubernetes = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        pi.mcpServers.kubernetes = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        zaly.mcpServers.kubernetes = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.kubernetes = {
      enabled = false;
      type = "local";
      command = [(getExe cfg.package)];
    };
  };
}
