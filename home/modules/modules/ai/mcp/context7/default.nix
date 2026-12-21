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
    modules.ai.registry.mcpServers.context7 = {
      command = getExe cfg.package;
      enabled = false;
    };
  };
}
