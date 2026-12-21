{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.zaly;
  json = pkgs.formats.json {};
  mcpConfig = lib.mapAttrs (_: server: removeAttrs server ["enabled"]) cfg.mcpServers;
  disabledMcpServers = builtins.sort builtins.lessThan (
    lib.attrNames (lib.filterAttrs (_: server: !(server.enabled or true)) cfg.mcpServers)
  );
  mcpResources = lib.optionalAttrs (disabledMcpServers != []) {
    resources.".".mcp.servers = map (name: "!${name}") disabledMcpServers;
  };
  desiredConfig =
    lib.recursiveUpdate
    (mcpResources // lib.optionalAttrs (mcpConfig != {}) {mcp = mcpConfig;})
    cfg.settings;
  nixConfig = json.generate "zaly-nix-config.json" desiredConfig;
in {
  options.modules.ai.agents.zaly = {
    enable = lib.mkEnableOption "zaly coding agent";

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.zaly;
      description = "zaly coding agent package from the pinned llm-agents input.";
    };

    settings = lib.mkOption {
      inherit (json) type;
      default = {};
      description = ''
        Nix-managed keys merged into ~/.config/zaly/config.json. Unmanaged keys
        (such as interactive /config, /resources, and project trust decisions)
        and credentials (~/.local/state/zaly/auth.json) remain writable and
        unmanaged.
      '';
    };

    models = lib.mkOption {
      inherit (json) type;
      default = {};
      description = ''
        Provider and model overrides written to ~/.config/zaly/models.json.
        Never put literal secrets here; use environment variable references
        ($VAR) or password-manager commands (!command).
      '';
    };

    mcpServers = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {};
      description = ''
        Native zaly MCP server definitions merged into ~/.config/zaly/config.json
        under `mcp`. Each owning MCP module can register its entry here.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    modules.ai.agents.zaly.mcpServers =
      lib.mapAttrs (_: server:
        {inherit (server) enabled;}
        // (
          if server.transport == "http"
          then {
            type = "http";
            inherit (server) url;
          }
          else
            {
              type = "stdio";
              inherit (server) command args;
            }
            // lib.optionalAttrs (server.env != []) {
              env = lib.genAttrs server.env (name: "\${${name}}");
            }
        ))
      (config.modules.ai.registry.resolveMcp "zaly");

    home = {
      # Linux OS-level shell sandboxing in zaly (@anthropic-ai/sandbox-runtime)
      # requires bubblewrap and socat; macOS uses built-in sandbox-exec.
      packages =
        [cfg.package]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
          pkgs.bubblewrap
          pkgs.socat
        ];

      # Merge Nix-managed keys into writable config.json so interactive /config,
      # /resources, and project trust updates continue working without clobbering.
      activation.zalySettings = lib.hm.dag.entryBetween ["linkGeneration"] ["writeBoundary"] ''
        if [ -z "''${DRY_RUN_CMD:-}" ]; then
          ${lib.getExe pkgs.python3} ${./merge-config.py} ${lib.escapeShellArgs [
          (toString nixConfig)
          "${config.xdg.configHome}/zaly/config.json"
          "${config.xdg.configHome}/zaly/.nix-managed.json"
        ]}
        fi
      '';
    };

    xdg.configFile = {
      "zaly/nix-config.json".source = nixConfig;
      "zaly/models.json" = lib.mkIf (cfg.models != {}) {
        source = json.generate "zaly-models.json" cfg.models;
      };
    };

    modules.ai.registry.targets.zaly = {
      base = "xdgConfig";
      root = "zaly/skills";
      # zaly does not enter symlinked directories when discovering skills.
      recursive = true;
    };
  };
}
