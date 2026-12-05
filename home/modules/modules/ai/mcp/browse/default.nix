{
  config,
  lib,
  inputs,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.mcp.browse;
  agents = config.modules.ai.agents;
  command = lib.getExe cfg.package;
in {
  options.modules.ai.mcp.browse = {
    enable = lib.mkEnableOption "Browse MCP browser control for enabled agents";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode-browse;
      description = "Browse package from the pinned llm-agents input";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package pkgs.ffmpeg] ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.xdg-utils;

    modules.ai.agents = {
      pi.mcpServers.browse = lib.mkIf agents.pi.enable {
        inherit command;
        args = ["mcp"];
        enabled = true;
      };
      claude-code.mcpServers.browse = lib.mkIf agents.claude-code.enable {
        type = "stdio";
        inherit command;
        args = ["mcp"];
        enabled = true;
      };
      codex.mcpServers.browse = lib.mkIf agents.codex.enable {
        inherit command;
        args = ["mcp"];
        enabled = true;
      };
      antigravity.mcpServers.browse = lib.mkIf agents.antigravity.enable {
        inherit command;
        args = ["mcp"];
        disabled = false;
      };
      kiro.settings.mcpServers.browse = lib.mkIf agents.kiro.enable {
        inherit command;
        args = ["mcp"];
        disabled = false;
      };
      github-copilot-cli.settings.mcpServers.browse = lib.mkIf agents.github-copilot-cli.enable {
        type = "local";
        inherit command;
        args = ["mcp"];
        tools = ["*"];
      };
    };

    # OpenCode v2 uses mcp.servers and disabled, unlike its legacy v1 schema.
    programs.opencode.settings.mcp.servers.browse = lib.mkIf agents.opencode.enable {
      type = "local";
      command = [command "mcp"];
      disabled = false;
    };
  };
}
