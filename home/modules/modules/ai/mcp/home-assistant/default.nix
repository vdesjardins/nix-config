{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.home-assistant;
  scopedIdentity = lib.optionalString (cfg.passageIdentityFile != null) ''
    export PASSAGE_IDENTITIES_FILE=${lib.escapeShellArg cfg.passageIdentityFile}
    export PASSAGE_ENV_REQUIRE_ALL=1
  '';
  command = pkgs.writeShellScript "mcp-home-assistant" ''
    export HASS_URL=${lib.escapeShellArg cfg.url}
    ${scopedIdentity}
    exec ${getExe my-packages.passage-env} \
      HASS_TOKEN=${lib.escapeShellArg cfg.tokenPassageEntry} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.home-assistant = {
    enable = mkEnableOption "read-only Home Assistant mcp server";

    passageIdentityFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime Passage identity used for this launcher only. Require all configured Passage entries when set.";
    };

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
