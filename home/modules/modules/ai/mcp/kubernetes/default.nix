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
    modules.ai.registry.mcpServers.kubernetes = {
      command = getExe cfg.package;
      enabled = false;
    };
  };
}
