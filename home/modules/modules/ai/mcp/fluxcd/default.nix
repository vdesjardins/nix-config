{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.fluxcd;
in {
  options.modules.ai.mcp.fluxcd = {
    enable = mkEnableOption "fluxcd mcp server";

    package = mkPackageOption pkgs "fluxcd-operator-mcp" {};
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.fluxcd = {
      command = getExe cfg.package;
      args = ["serve"];
      env = ["KUBECONFIG"];
      enabled = false;
    };
  };
}
