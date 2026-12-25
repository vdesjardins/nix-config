{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.home-assistant;
  command = pkgs.writeShellScript "mcp-home-assistant" ''
    export HASS_URL=${lib.escapeShellArg cfg.url}
    exec ${getExe my-packages.passage-env} \
      HASS_TOKEN=${lib.escapeShellArg cfg.tokenPassageEntry} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.home-assistant = {
    enable = mkEnableOption "read-only Home Assistant mcp server";

    package = mkPackageOption my-packages "mcp-home-assistant" {};

    url = lib.mkOption {
      type = lib.types.str;
      description = "Base URL of the Home Assistant instance";
    };

    tokenPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/home-assistant/${config.home.username}/token";
      description = "Passage entry holding a long-lived access token of a dedicated non-admin Home Assistant user.";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.home-assistant = {
      command = "${command}";
      enabled = false;
    };
  };
}
