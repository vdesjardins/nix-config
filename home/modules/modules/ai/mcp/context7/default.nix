{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.context7;
in {
  options.modules.ai.mcp.context7 = {
    enable = mkEnableOption "context7 mcp server";

    package = mkPackageOption my-packages "context7" {};
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.context7 = {
        command = getExe cfg.package;
      };

      ai.agents = {
        antigravity.mcpServers.context7 = {
          command = getExe cfg.package;
          args = [];
          disabled = true;
        };

        codex.mcpServers.context7 = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        claude-code.mcpServers.context7 = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        pi.mcpServers.context7 = {
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };

        zaly.mcpServers.context7 = {
          type = "stdio";
          command = getExe cfg.package;
          args = [];
          enabled = false;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.context7 = {
      enabled = false;
      type = "local";
      command = [(getExe cfg.package)];
    };
  };
}
