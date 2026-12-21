{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkOption mkIf getExe';
  inherit (lib.types) package;

  cfg = config.modules.ai.mcp.fff;
  fffMcpBin = getExe' cfg.package "fff-mcp";
in {
  options.modules.ai.mcp.fff = {
    enable = mkEnableOption "fff mcp server";

    package = mkOption {
      type = package;
      default = inputs.fff.packages.${pkgs.stdenv.hostPlatform.system}.fff-mcp;
      description = "The fff-mcp package to use.";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.fff = {
      command = fffMcpBin;
      # Pi uses the native @ff-labs/pi-fff extension instead of the MCP server.
      agents.pi.enabled = false;
    };
  };
}
