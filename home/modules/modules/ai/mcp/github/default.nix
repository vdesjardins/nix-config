{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.github;
in {
  options.modules.ai.mcp.github = {
    enable = mkEnableOption "github mcp server";

    package = mkPackageOption my-packages "github-mcp-server" {};

    personalAccessToken = lib.mkOption {
      type = lib.types.str;
      default = "$(${pkgs.passage}/bin/passage apis/github/${config.home.username}/default 2>/dev/null || echo 'not-set')";
      description = "GitHub Personal Access Token for GitHub MCP server";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.github = {
      command = getExe cfg.package;
      args = ["stdio"];
      env = ["GITHUB_PERSONAL_ACCESS_TOKEN"];
      enabled = false;
    };

    programs.zsh.initContent = ''
      mkdir -p ~/.local/share/github-cmp-server/
    '';
    home.sessionVariables.GITHUB_PERSONAL_ACCESS_TOKEN = cfg.personalAccessToken;
  };
}
