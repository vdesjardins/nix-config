{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools."coding-agent-search";
in {
  options.modules.ai.tools."coding-agent-search" = {
    enable = mkEnableOption "coding-agent-search - code search tool for LLM agents";

    package = mkOption {
      type = types.package;
      description = "Caller-supplied coding-agent-search package (no longer distributed by llm-agents).";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];
  };
}
