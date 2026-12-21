{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.nixos;
in {
  options.modules.ai.mcp.nixos = {
    enable = mkEnableOption "nixos mcp server";

    package = mkPackageOption pkgs "mcp-nixos" {};
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.nixos = {
      command = getExe cfg.package;
      enabled = false;
    };
  };
}
