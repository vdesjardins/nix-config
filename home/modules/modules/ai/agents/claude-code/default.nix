{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.claude-code;
  json = pkgs.formats.json {};
in {
  options.modules.ai.agents.claude-code = {
    enable = lib.mkEnableOption "Claude Code with module-owned MCP and skills";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.claude-code;
      description = "Claude Code package from the pinned llm-agents input.";
    };
    settings = lib.mkOption {
      inherit (json) type;
      default = {};
      description = "Claude Code settings merged into its writable settings.json.";
    };
    mcpServers = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {};
      description = "Native MCP definitions contributed by each owning feature module.";
    };
  };

  config = lib.mkIf cfg.enable {
    modules.ai.agents.claude-code.mcpServers =
      lib.mapAttrs (_: server:
        {inherit (server) enabled;}
        // (
          if server.transport == "http"
          then {
            type = "http";
            inherit (server) url;
          }
          else {
            type = "stdio";
            inherit (server) command args;
          }
        ))
      (config.modules.ai.registry.resolveMcp "claude-code");

    programs.claude-code = {
      enable = true;
      inherit (cfg) package mcpServers;
      mutableSettings = true;
      # Supply an empty base so Home Manager recomputes the complete disabled
      # list even when the last disabled server is removed or enabled.
      settings =
        lib.recursiveUpdate {
          disabledMcpjsonServers = [];
          # Same reason: a hook whose owning module is disabled would otherwise
          # stay in the writable settings.json.
          hooks = {
            SessionStart = [];
            UserPromptSubmit = [];
          };
          permissions.defaultMode = "bypassPermissions";
          skipDangerousModePermissionPrompt = true;
          env = {
            CLAUDE_CODE_ENABLE_TELEMETRY = "1";
            CLAUDE_CODE_ENHANCED_TELEMETRY_BETA = "1";
            OTEL_TRACES_EXPORTER = "otlp";
            OTEL_LOG_USER_PROMPTS = "0";
            OTEL_LOG_TOOL_DETAILS = "0";
            OTEL_LOG_TOOL_CONTENT = "0";
            OTEL_METRICS_EXPORTER = "otlp";
            OTEL_LOGS_EXPORTER = "otlp";
            OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf";
            OTEL_EXPORTER_OTLP_ENDPOINT = "http://127.0.0.1:4318";
          };
        }
        cfg.settings;
    };

    modules.ai = {
      registry.targets.claude-code = {
        base = "home";
        root = ".claude/skills";
      };

      tools.diagnose-crash.agents.claude = {
        command = lib.mkDefault "claude";
      };
    };
  };
}
