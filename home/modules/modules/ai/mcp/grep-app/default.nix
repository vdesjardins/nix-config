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
    modules.ai.registry.mcpServers.grep-app = {
      transport = "http";
      url = "https://mcp.grep.app";
    };
  };
}
