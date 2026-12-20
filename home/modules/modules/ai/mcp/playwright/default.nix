{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkPackageOption mkIf getExe;

  cfg = config.modules.ai.mcp.playwright;
in {
  options.modules.ai.mcp.playwright = {
    enable = mkEnableOption "playwright mcp server";

    package = mkPackageOption my-packages "playwright-mcp" {};

    executable = lib.mkOption {
      type = lib.types.path;
      default =
        if pkgs.stdenv.hostPlatform.isDarwin
        then lib.getExe pkgs.google-chrome
        else lib.getExe pkgs.chromium;
    };
  };

  config = mkIf cfg.enable {
    modules = {
      desktop.editors.nixvim.ai.mcpServers.playwright = {
        command = getExe cfg.package;
        args = [
          "--executable-path"
          cfg.executable
        ];
      };

      ai.agents = {
        antigravity.mcpServers.playwright = {
          command = getExe cfg.package;
          args = ["--executable-path" cfg.executable];
          disabled = true;
        };

        codex.mcpServers.playwright = {
          command = getExe cfg.package;
          args = ["--executable-path" cfg.executable];
          enabled = false;
        };

        claude-code.mcpServers.playwright = {
          type = "stdio";
          command = getExe cfg.package;
          args = ["--executable-path" cfg.executable];
          enabled = false;
        };

        pi.mcpServers.playwright = {
          command = getExe cfg.package;
          args = ["--executable-path" cfg.executable];
          enabled = false;
        };

        zaly.mcpServers.playwright = {
          type = "stdio";
          command = getExe cfg.package;
          args = ["--executable-path" cfg.executable];
          enabled = false;
        };
      };
    };

    modules.ai.agents.opencode.mcpServers.playwright = {
      enabled = false;
      type = "local";
      command = [
        (getExe cfg.package)
        "--executable-path"
        cfg.executable
      ];
    };
  };
}
