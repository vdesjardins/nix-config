{
  config,
  inputs,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.parallel;

  # WAITING(llm-agents): Drop once parallel-cli pins sqlalchemy-bigquery >= 1.19.0;
  # older releases fail to import with SQLAlchemy 2.1.
  fixSqlalchemyBigquery = dependency:
    if lib.getName dependency == "sqlalchemy-bigquery" && lib.versionOlder dependency.version "1.19.0"
    then
      dependency.overridePythonAttrs {
        version = "1.19.0";
        src = pkgs.fetchPypi {
          pname = "sqlalchemy_bigquery";
          version = "1.19.0";
          hash = "sha256-d4oPKQRrbvV1oUUMNoeka1FVL0zsjXyP9bN0O5NB9VM=";
        };
      }
    else dependency;

  skills = [
    "parallel-web-search"
    "parallel-web-extract"
    "parallel-deep-research"
    "parallel-data-enrichment"
    "parallel-findall"
    "parallel-monitor"
    "parallel-cli-setup"
    "status"
    "result"
  ];
in {
  options.modules.ai.tools.parallel = {
    enable = mkEnableOption "Parallel CLI and agent skills";

    package = mkOption {
      type = types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.parallel-cli.overridePythonAttrs (old: {
        # The metadata check looks the distribution up by pname.
        pname = "parallel-web-tools";
        dependencies = map fixSqlalchemyBigquery old.dependencies;
      });
      defaultText = lib.literalExpression "inputs.llm-agents.packages.\${system}.parallel-cli";
      description = "The parallel-cli package to use";
    };

    skills = {
      enable = mkEnableOption "Parallel Agent Skills (web search, extract, deep research, enrichment)";

      package = mkOption {
        type = types.package;
        default = my-packages.parallel-agent-skills;
        description = "The Parallel Agent Skills package to use";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package] ++ lib.optionals cfg.skills.enable [cfg.skills.package];

    modules.ai.registry.skills = mkIf cfg.skills.enable (
      lib.genAttrs skills (skill: {
        source = "${cfg.skills.package}/skills/${skill}";
      })
    );
  };
}
