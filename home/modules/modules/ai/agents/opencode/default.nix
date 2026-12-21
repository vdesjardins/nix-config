{
  config,
  lib,
  inputs,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.agents.opencode;
  opencodePackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
  # OpenCode 2.4.5 initializes its trace/log exporters from this endpoint,
  # independently of the legacy experimental.openTelemetry setting.
  # Keep this scoped to OpenCode, including its background server.
  telemetryPackage = pkgs.symlinkJoin {
    name = "${opencodePackage.name}-otel";
    paths = [opencodePackage];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      wrapProgram "$out/bin/opencode2" \
        --set-default OTEL_EXPORTER_OTLP_ENDPOINT http://127.0.0.1:4318
    '';
    inherit (opencodePackage) meta;
  };
in {
  options.modules.ai.agents.opencode = {
    enable = mkEnableOption "opencode";

    plugins = mkOption {
      type = types.attrsOf types.path;
      default = {};
      description = ''
        Plugin files installed to ~/.config/opencode/plugins/<name>. Each
        owning module registers its own entry.
      '';
    };

    mcpServers = mkOption {
      type = types.attrsOf types.anything;
      default = {};
      description = ''
        MCP servers merged verbatim into `programs.opencode.settings.mcp`.
        Each MCP module registers its own entry here when enabled. Entries
        follow the schema of the key they are written under (for example
        `servers.<name>` for the OpenCode v2 layout).
      '';
    };

    daemon = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Enable OpenCode daemon service (systemd on Linux, launchd on macOS).

          When enabled, the background service will start automatically and handle
          the OpenCode web interface or serve commands as configured.
        '';
      };
    };

    web = {
      port = mkOption {
        type = types.port;
        default = 4096;
        description = "Loopback port for the OpenCode server";
      };

      tailscale = {
        enable = mkEnableOption "tailnet-only HTTPS through Tailscale Serve (Linux)";
        serviceName = mkOption {
          type = types.strMatching "[a-z0-9][a-z0-9-]*";
          default = "opencode";
          description = "Named Tailscale Service (requires a tagged and approved host)";
        };
        httpsPort = mkOption {
          type = types.port;
          default = 443;
          description = "HTTPS port on the service's dedicated Tailscale virtual IP";
        };
      };

      command = mkOption {
        type = types.enum ["serve"];
        default = "serve";
        description = ''
          OpenCode 2 command run by the systemd/launchd background service.

          OpenCode 2 no longer provides the `web` command. The `serve` command
          starts its v2 API server in the foreground.
        '';
      };

      environment = mkOption {
        type = types.attrsOf types.str;
        default = {};
        description = ''
          Environment variables to set in the OpenCode background service (systemd on Linux, launchd on macOS).

          These are merged with any existing environment variables:
          - On systemd: Appended to the Service Environment list
          - On launchd: Merged into EnvironmentVariables (your values override existing ones)

          Example usage:
          ```nix
          modules.ai.agents.opencode = {
            enable = true;
            web.command = "serve";
            web.environment = {
              OPENCODE_LOG_LEVEL = "debug";
              OPENCODE_PORT = "3000";
              OPENCODE_MAX_WORKERS = "4";
            };
          };
          ```
        '';
        example = {
          OPENCODE_LOG_LEVEL = "debug";
          OPENCODE_PORT = "3000";
          OPENCODE_DATABASE_URL = "postgresql://...";
        };
      };

      extraArgs = mkOption {
        type = types.listOf types.str;
        default = [];
        description = ''
          Extra arguments to pass to the OpenCode command.

          These arguments are appended to the command line when starting
          the background service.

          Example usage:
          ```nix
          modules.ai.agents.opencode = {
            enable = true;
            web.command = "serve";
            web.extraArgs = ["--port" "3000" "--verbose"];
          };
          ```
        '';
        example = ["--port" "3000" "--verbose"];
      };
    };
  };

  config = mkIf cfg.enable {
    programs = {
      opencode = {
        enable = true;

        package = telemetryPackage;

        settings = {
          share = "disabled";

          experimental.openTelemetry = true;

          default_agent = "plan";

          instructions = [
            ".instructions.md"
            "CONTRIBUTING.md"
            ".github/*.md"
          ];

          plugin = ["@tarquinen/opencode-dcp@latest"];

          mcp = cfg.mcpServers;

          permission = {
            "*" = "allow";
          };

          provider = {
            "llama.cpp" = {
              npm = "@ai-sdk/openai-compatible";
              name = "llama-server (local)";
              options = {
                baseURL = "http://localhost:11450/v1";
              };
              models = {
                "ggml-org/gpt-oss-20b-GGUF" = {
                  name = "gpt-oss-20b";
                  tools = true;
                };
                "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF:Q2_K_XL" = {
                  name = "Qwen3-Coder: a3b-30b";
                  limit = {
                    context = 262144;
                    output = 65536;
                  };
                };
              };
            };
            ollama = {
              npm = "@ai-sdk/openai-compatible";
              name = "ollama";
              options = {
                baseURL = "http://localhost:11434/v1";
              };
              models = {
                "gpt-oss:20b" = {
                  tools = true;
                };
              };
            };
          };
        };
      };

      zsh.shellAliases = {
        oc = "opencode2";
        oce = "opencode2 export";
        oci = "opencode2 import";
        ocs = "opencode2 service status";
        soc = "srt opencode2";
        yoc = "opencode2 --auto";
        yocr = "opencode2 run --auto";
      };
    };

    systemd.user.services.opencode-web = mkIf cfg.daemon.enable {
      Unit.Description = "OpenCode server";
      Install.WantedBy = ["default.target"];
      Service = {
        Restart = "on-failure";
        RestartSec = 5;
        Environment = lib.mapAttrsToList (k: v: "${k}=${v}") cfg.web.environment;
        EnvironmentFile = ["%h/.local/share/opencode/server-password"];
        ExecStart =
          lib.mkForce
          "${lib.getExe config.programs.opencode.package} ${cfg.web.command} --hostname 127.0.0.1 --port ${toString cfg.web.port} ${lib.escapeShellArgs cfg.web.extraArgs}";
      };
    };

    systemd.user.services.opencode-tailscale = mkIf (cfg.daemon.enable && cfg.web.tailscale.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit = {
        Description = "Tailnet-only HTTPS for OpenCode";
        After = ["opencode-web.service"];
        Requires = ["opencode-web.service"];
        PartOf = ["opencode-web.service"];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${lib.getExe pkgs.tailscale} serve --yes --bg --service=svc:${cfg.web.tailscale.serviceName} --https=${toString cfg.web.tailscale.httpsPort} http://127.0.0.1:${toString cfg.web.port}";
        ExecStop = "${lib.getExe pkgs.tailscale} serve clear svc:${cfg.web.tailscale.serviceName}";
        Restart = "on-failure";
        RestartSec = 10;
      };
      Install.WantedBy = ["default.target"];
    };

    home.activation.opencode-server-password = lib.mkIf cfg.daemon.enable (lib.hm.dag.entryAfter ["writeBoundary"] ''
      mkdir -p "$HOME/.local/share/opencode"
      PASSWORD="$(PASSAGE_AGE=${pkgs.rage}/bin/rage ${pkgs.passage}/bin/passage services/opencode/credentials 2>/dev/null || true)"
      printf 'OPENCODE_SERVER_PASSWORD=%s\n' "$PASSWORD" > "$HOME/.local/share/opencode/server-password"
      chmod 600 "$HOME/.local/share/opencode/server-password"
    '');

    launchd.agents.opencode-web = mkIf cfg.daemon.enable {
      config = {
        EnvironmentVariables =
          (config.launchd.agents.opencode-web.config.EnvironmentVariables or {}) // cfg.web.environment;
        ProgramArguments =
          [
            (lib.getExe config.programs.opencode.package)
            cfg.web.command
          ]
          ++ cfg.web.extraArgs;
      };
    };

    xdg.configFile =
      lib.mapAttrs' (
        name: source: lib.nameValuePair "opencode/plugins/${name}" {inherit source;}
      )
      cfg.plugins
      // {
        "opencode/dcp.jsonc".text = builtins.toJSON {
          "$schema" = "https://raw.githubusercontent.com/Opencode-DCP/opencode-dynamic-context-pruning/master/dcp.schema.json";
          enabled = true;
          debug = false;
          pruneNotification = "detailed";
          pruneNotificationType = "chat";
          commands = {
            enabled = true;
            protectedTools = [];
          };
          turnProtection = {
            enabled = false;
            turns = 4;
          };
          protectedFilePatterns = [];
          compress = {
            permission = "allow";
            showCompression = false;
            maxContextLimit = 100000;
            nudgeFrequency = 10;
            protectedTools = [];
          };
          strategies = {
            deduplication = {
              enabled = true;
              protectedTools = [];
            };
            purgeErrors = {
              enabled = true;
              turns = 4;
              protectedTools = [];
            };
          };
        };
      };

    modules.shell.nushell.globalAliases = {
      oc = "opencode2";
      oce = "opencode2 export";
      oci = "opencode2 import";
      ocs = "opencode2 service status";
      soc = "srt opencode2";
      yoc = "opencode2 --auto";
      yocr = "opencode2 run --auto";
    };

    modules.ai = {
      agents.opencode.mcpServers.servers =
        lib.mapAttrs (_: server:
          {disabled = !server.enabled;}
          // (
            if server.transport == "http"
            then {
              type = "remote";
              inherit (server) url;
            }
            else
              {
                type = "local";
                command = [server.command] ++ server.args;
              }
              // lib.optionalAttrs (server.env != []) {
                environment = lib.genAttrs server.env (name: "{env:${name}}");
              }
          ))
        (config.modules.ai.registry.resolveMcp "opencode");

      registry.targets.opencode = {
        base = "xdgConfig";
        root = "opencode/skills";
      };

      tools.diagnose-crash.agents.opencode = {
        command = "opencode2";
        promptArgs = ["--prompt"];
      };
    };

    home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.libnotify];
  };
}
