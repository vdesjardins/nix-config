{
  config,
  lib,
  pkgs,
  my-packages,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.github;
  scopedIdentity = lib.optionalString (cfg.passageIdentityFile != null) ''
    export PASSAGE_IDENTITIES_FILE=${lib.escapeShellArg cfg.passageIdentityFile}
    export PASSAGE_ENV_REQUIRE_ALL=1
  '';
  command = pkgs.writeShellScript "github-mcp-server" ''
    ${scopedIdentity}
    exec ${getExe my-packages.passage-env} \
      GITHUB_PERSONAL_ACCESS_TOKEN=${lib.escapeShellArg cfg.personalAccessTokenPassageEntry} \
      -- ${getExe cfg.package} "$@"
  '';
in {
  options.modules.ai.mcp.github = {
    enable = mkEnableOption "github mcp server";

    passageIdentityFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime Passage identity used for this launcher only. Require all configured Passage entries when set.";
    };

    package = mkPackageOption my-packages "github-mcp-server" {};

    personalAccessTokenPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "apis/github/${config.home.username}/default";
      description = "Passage entry holding the GitHub Personal Access Token.";
    };
  };

  config = mkIf cfg.enable {
    modules.ai.registry.mcpServers.github = {
      command = "${command}";
      args = ["stdio"];
      enabled = false;
    };

    programs.zsh.initContent = ''
      mkdir -p ~/.local/share/github-cmp-server/
    '';
  };
}
