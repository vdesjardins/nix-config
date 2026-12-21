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
    modules.ai.registry.mcpServers.git = {
      command = getExe cfg.package;
      enabled = false;
    };
  };
}
