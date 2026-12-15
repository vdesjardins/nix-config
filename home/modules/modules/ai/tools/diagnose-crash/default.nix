{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.tools.diagnose-crash;

  agentsConfig = pkgs.writeText "diagnose-crash-agents.json" (builtins.toJSON {
    inherit (cfg) defaultAgent agents;
  });

  diagnoseCrashPackage = pkgs.writeShellApplication {
    name = "diagnose-crash";
    runtimeInputs = with pkgs; [
      fzf
      systemd
    ];
    text = ''
      export DIAGNOSE_AGENTS_CONFIG="''${DIAGNOSE_AGENTS_CONFIG:-${agentsConfig}}"
      exec ${lib.getExe pkgs.python3} ${./diagnose-crash.py} "$@"
    '';
  };
in {
  options.modules.ai.tools.diagnose-crash = {
    enable = lib.mkEnableOption "diagnose-crash on-demand coredumpctl crash diagnosis CLI";

    defaultAgent = lib.mkOption {
      type = lib.types.str;
      default = "pi";
      description = "Default registered agent name when --agent and $DIAGNOSE_AGENT are not set.";
    };

    agents = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          command = lib.mkOption {
            type = lib.types.str;
            description = "Executable name or path for the agent CLI.";
          };
          promptArgs = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "CLI arguments inserted immediately before the prompt string.";
          };
        };
      });
      default = {};
      description = "Coding agents registered by their owning modules to handle crash diagnosis prompts.";
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = diagnoseCrashPackage;
      description = "The diagnose-crash CLI package to install.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [cfg.package];
  };
}
