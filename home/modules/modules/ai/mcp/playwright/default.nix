{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.playwright;
in {
  options.modules.ai.mcp.playwright = {
    enable = mkEnableOption "playwright mcp server";

    package = mkPackageOption my-packages "playwright-mcp" {};

    executable = lib.mkOption {
      type = lib.types.path;
      default =
        if pkgs.stdenv.hostPlatform.isDarwin
        then lib.getExe pkgs.google-chrome
        else lib.getExe pkgs.chromium;
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.playwright = {
      command = getExe cfg.package;
      args = ["--executable-path" cfg.executable];
      enabled = false;
    };
  };
}
