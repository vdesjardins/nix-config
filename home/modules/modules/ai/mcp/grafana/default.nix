{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.grafana;
  scopedIdentity = lib.optionalString (cfg.passageIdentityFile != null) ''
    export PASSAGE_IDENTITIES_FILE=${lib.escapeShellArg cfg.passageIdentityFile}
    export PASSAGE_ENV_REQUIRE_ALL=1
  '';
  command = pkgs.writeShellScript "mcp-grafana" ''
    export GRAFANA_URL=${lib.escapeShellArg cfg.grafanaUrl}
    ${scopedIdentity}
    ${lib.optionalString (cfg.passageIdentityFile != null) "unset GRAFANA_USERNAME GRAFANA_PASSWORD"}
    exec ${getExe my-packages.passage-env} \
      GRAFANA_SERVICE_ACCOUNT_TOKEN=${lib.escapeShellArg cfg.grafanaServiceAccountTokenPassageEntry} \
      ${lib.optionalString (cfg.passageIdentityFile == null) ''GRAFANA_USERNAME=${lib.escapeShellArg cfg.grafanaUsernamePassageEntry} GRAFANA_PASSWORD=${lib.escapeShellArg cfg.grafanaPasswordPassageEntry}''} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.grafana = {
    enable = mkEnableOption "grafana mcp server";

    passageIdentityFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime Passage identity used for this launcher only. Require all configured Passage entries when set.";
    };

    package = mkPackageOption my-packages "mcp-grafana" {};

    grafanaUrl = lib.mkOption {
      type = lib.types.str;
      description = "Grafana URL for Grafana MCP server";
    };
    grafanaServiceAccountTokenPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/grafana/${config.home.username}/token";
      description = "Passage entry holding the Grafana service account token.";
    };
    grafanaUsernamePassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/grafana/${config.home.username}/username";
      description = "Passage entry holding the Grafana username.";
    };
    grafanaPasswordPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/grafana/${config.home.username}/password";
      description = "Passage entry holding the Grafana password.";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.grafana = {
      command = "${command}";
      enabled = false;
    };
  };
}
