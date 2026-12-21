{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.codex;
  toml = pkgs.formats.toml {};
  json = pkgs.formats.json {};
  python = pkgs.python3.withPackages (ps: [ps.tomlkit]);
  defaultSettings = {
    features.omit_skill_descriptions = false;
    skills = {
      catalog_layout = "legacy";
      max_context_tokens = 10000;
    };
    approval_policy = "never";
    sandbox_mode = "danger-full-access";
    otel = {
      log_user_prompt = false;
      exporter."otlp-http" = {
        endpoint = "http://127.0.0.1:4318/v1/logs";
        protocol = "binary";
      };
      trace_exporter."otlp-http" = {
        endpoint = "http://127.0.0.1:4318/v1/traces";
        protocol = "binary";
      };
      metrics_exporter."otlp-http" = {
        endpoint = "http://127.0.0.1:4318/v1/metrics";
        protocol = "binary";
      };
    };
  };
  hooksFile = "${config.home.homeDirectory}/.codex/hooks.json";
  # Codex runs a hook only when config.toml holds the SHA-256 of its canonical
  # JSON (sorted keys, defaults filled in) under a key naming its position in
  # hooks.json. Every command hook written here is trusted, so owners only
  # declare hooks. Algorithm: atuin's hook_trust.rs, which matches the hashes
  # Codex itself reports.
  snakeCase = lib.replaceStrings lib.upperChars (map (c: "_${c}") lib.lowerChars);
  eventKey = event: lib.removePrefix "_" (snakeCase event);
  matcherlessEvents = ["UserPromptSubmit" "Stop" "Interrupt"];
  handlerTrust = event: g: group: h: handler:
    lib.optional ((handler.type or "") == "command") (lib.nameValuePair "${hooksFile}:${eventKey event}:${toString g}:${toString h}" {
      # Codex omits absent fields, and ignores matchers on some events.
      trusted_hash = "sha256:${builtins.hashString "sha256" (builtins.toJSON ({
          event_name = eventKey event;
          hooks = [
            ({
                async = handler.async or false;
                inherit (handler) command type;
                timeout = handler.timeout or 600;
              }
              // lib.optionalAttrs (handler ? statusMessage) {inherit (handler) statusMessage;})
          ];
        }
        // lib.optionalAttrs (group ? matcher && !(builtins.elem event matcherlessEvents)) {inherit (group) matcher;}))}";
    });
  groupTrust = event: g: group: lib.concatLists (lib.imap0 (handlerTrust event g group) (group.hooks or []));
  trustedHooks = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList (
      event: groups: lib.concatLists (lib.imap0 (groupTrust event) groups)
    )
    cfg.hooks));
  nixConfig = toml.generate "codex-nix-config.toml" (
    lib.recursiveUpdate (lib.recursiveUpdate defaultSettings cfg.settings) ({mcp_servers = cfg.mcpServers;} // lib.optionalAttrs (trustedHooks != {}) {hooks.state = trustedHooks;})
  );
in {
  options.modules.ai.agents.codex = {
    enable = lib.mkEnableOption "Codex CLI AI agent";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.codex;
      description = "Codex package from the pinned llm-agents input.";
    };
    settings = lib.mkOption {
      inherit (toml) type;
      default = {};
      description = "Nix-managed Codex settings; authentication remains unmanaged.";
    };
    hooks = lib.mkOption {
      inherit (json) type;
      default = {};
      description = ''
        Hook events written to ~/.codex/hooks.json. Codex runs a hook only
        when its hash is trusted; this module records that for each command hook.
      '';
    };
    mcpServers = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {};
      description = "Native Codex MCP definitions contributed by each owning MCP module.";
    };
  };

  config = lib.mkIf cfg.enable {
    modules.ai = {
      agents.codex.mcpServers =
        lib.mapAttrs (_: server:
          {inherit (server) enabled;}
          // (
            if server.transport == "http"
            then {inherit (server) url;}
            else
              {inherit (server) command args;}
              // lib.optionalAttrs (server.env != []) {env_vars = server.env;}
          ))
        (config.modules.ai.registry.resolveMcp "codex");

      registry.targets.codex = {
        base = "home";
        root = ".agents/skills";
        directoryLinks = true;
      };

      tools.diagnose-crash.agents.codex = {
        command = "codex";
      };
    };

    home = {
      packages = [cfg.package] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.bubblewrap];
      file = {
        ".codex/nix-config.toml".source = nixConfig;
        ".codex/hooks.json" = lib.mkIf (cfg.hooks != {}) {
          source = json.generate "codex-hooks.json" {inherit (cfg) hooks;};
        };
      };
      # Run before old Home Manager links are cleaned up so migration preserves
      # any existing config, atomically replacing its store symlink if necessary.
      activation.codexSettings = lib.hm.dag.entryBetween ["linkGeneration"] ["writeBoundary"] ''
        if [ -z "''${DRY_RUN_CMD:-}" ]; then
          ${lib.getExe python} ${./merge-config.py} ${lib.escapeShellArgs [
          (toString nixConfig)
          "${config.home.homeDirectory}/.codex/config.toml"
          "${config.home.homeDirectory}/.codex/nix-managed.json"
        ]}
        fi
      '';
    };
  };
}
