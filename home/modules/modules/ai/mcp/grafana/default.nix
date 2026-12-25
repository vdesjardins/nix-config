{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.grafana;
  command = pkgs.writeShellScript "mcp-grafana" ''
    export GRAFANA_URL=${lib.escapeShellArg cfg.grafanaUrl}
    exec ${getExe my-packages.passage-env} \
      GRAFANA_SERVICE_ACCOUNT_TOKEN=${lib.escapeShellArg cfg.grafanaServiceAccountTokenPassageEntry} \
      GRAFANA_USERNAME=${lib.escapeShellArg cfg.grafanaUsernamePassageEntry} \
      GRAFANA_PASSWORD=${lib.escapeShellArg cfg.grafanaPasswordPassageEntry} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.grafana = {
    enable = mkEnableOption "grafana mcp server";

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
