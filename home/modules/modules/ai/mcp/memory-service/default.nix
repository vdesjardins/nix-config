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
    modules.ai.registry.mcpServers.memory_service = {
      command = getExe cfg.package;
      args = ["server"];
    };
  };
}
