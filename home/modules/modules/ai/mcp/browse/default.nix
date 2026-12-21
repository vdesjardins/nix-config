{
  config,
  lib,
  inputs,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.mcp.browse;
  command = lib.getExe cfg.package;
in {
  options.modules.ai.mcp.browse = {
    enable = lib.mkEnableOption "Browse MCP browser control for enabled agents";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode-browse.overrideAttrs (old: {
        # Relay tests allow only two seconds for mock browsers to connect.
        # Avoid contention between concurrent browser instances on busy builders.
        checkFlags = (old.checkFlags or []) ++ ["--test-threads=1"];
      });
      description = "Browse package from the pinned llm-agents input";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package pkgs.ffmpeg] ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.xdg-utils;

    modules.ai.registry.mcpServers.browse = {
      inherit command;
      args = ["mcp"];
    };
  };
}
