{
  config,
  lib,
  inputs,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption unique;
  inherit (lib.options) mkEnableOption;
  inherit (lib.types) attrs listOf str;

  cfg = config.modules.ai.tools.sandbox-runtime;

  defaultSettings = {
    network = {
      allowedDomains = [
        "github.com"
        "*.github.com"
        "lfs.github.com"
        "api.github.com"
        "mcp.grep.app"
      ];
      deniedDomains = [];
      allowUnixSockets = [
        "/nix/var/nix/daemon-socket/socket"
      ];
    };
    filesystem = {
      denyRead = unique cfg.filesystem.denyRead;
      allowWrite = unique (["."] ++ cfg.filesystem.allowWrite);
      denyWrite = unique cfg.filesystem.denyWrite;
    };
  };

  mergedSettings = lib.recursiveUpdate defaultSettings cfg.settings;
in {
  options.modules.ai.tools.sandbox-runtime = {
    enable = mkEnableOption "sandbox-runtime for AI agent execution environments";

    filesystem = {
      allowWrite = mkOption {
        type = listOf str;
        default = [];
        description = "Additional paths writable inside the sandbox alongside `.`. Composable across modules.";
      };

      denyRead = mkOption {
        type = listOf str;
        default = [];
        description = "Paths blocked from reading inside the sandbox. Composable across modules.";
      };

      denyWrite = mkOption {
        type = listOf str;
        default = [];
        description = "Paths blocked from writing inside the sandbox. Composable across modules.";
      };
    };

    settings = mkOption {
      type = attrs;
      default = {};
      description = ''
        Additional srt settings to deep-merge over the defaults.
        User-provided values take priority; arrays are replaced (not concatenated).
        See https://github.com/anthropic-experimental/sandbox-runtime for schema.
      '';
    };
  };

  config = mkIf cfg.enable {
    home.packages = [
      inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.sandbox-runtime
    ];

    home.file.".srt-settings.json".text = builtins.toJSON mergedSettings;
  };
}
