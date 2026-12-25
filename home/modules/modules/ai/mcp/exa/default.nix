{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.exa;
  command = pkgs.writeShellScript "exa-mcp-server" ''
    exec ${getExe my-packages.passage-env} \
      EXA_API_KEY=${lib.escapeShellArg cfg.exaApiKeyPassageEntry} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.exa = {
    enable = mkEnableOption "exa MCP server";

    package = mkPackageOption my-packages "exa-mcp-server" {};

    exaApiKeyPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/exa/${config.home.username}/default";
      description = "Passage entry holding the Exa API key (https://dashboard.exa.ai/api-keys).";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.exa = {
      command = "${command}";
      enabled = false;
    };
  };
}
