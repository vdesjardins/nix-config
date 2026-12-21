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
    modules.ai.registry.mcpServers.sequential-thinking = {
      command = getExe cfg.package;
    };
  };
}
