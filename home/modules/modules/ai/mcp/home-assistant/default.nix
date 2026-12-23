{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.home-assistant;
in {
  options.modules.ai.mcp.home-assistant = {
    enable = mkEnableOption "read-only Home Assistant mcp server";

    package = mkPackageOption my-packages "mcp-home-assistant" {};

    url = lib.mkOption {
      type = lib.types.str;
      description = "Base URL of the Home Assistant instance";
    };

    token = lib.mkOption {
      type = lib.types.str;
      default = "$(${pkgs.passage}/bin/passage apis/home-assistant/${config.home.username}/token 2>/dev/null || echo 'not-set')";
      description = "Shell expression for a long-lived access token of a dedicated non-admin Home Assistant user";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.home-assistant = {
      command = getExe cfg.package;
      env = ["HASS_URL" "HASS_TOKEN"];
      enabled = false;
    };

    home.sessionVariables = {
      HASS_URL = cfg.url;
      HASS_TOKEN = cfg.token;
    };
  };
}
