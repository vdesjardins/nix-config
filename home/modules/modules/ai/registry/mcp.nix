{
  config,
  lib,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.modules.ai.registry;

  errorFor = id: s: let
    prefix = "modules.ai.registry.mcpServers.${id}";
  in
    if s.transport == "stdio" && s.command == null
    then "${prefix}: stdio transport requires `command`"
    else if s.transport == "stdio" && s.url != null
    then "${prefix}: stdio transport does not accept `url`"
    else if s.transport == "http" && s.url == null
    then "${prefix}: http transport requires `url`"
    else if s.transport == "http" && (s.command != null || s.args != [] || s.env != [])
    then "${prefix}: http transport does not accept `command`, `args` or `env`"
    else null;

  errors = lib.filter (e: e != null) (lib.mapAttrsToList errorFor cfg.mcpServers);
  valid = lib.filterAttrs (id: s: errorFor id s == null) cfg.mcpServers;

  resolve = agent:
    lib.optionalAttrs cfg.enable (lib.mapAttrs (_: s: {
        inherit (s) transport command args url env;
        enabled = let
          override = (s.agents.${agent} or {}).enabled or null;
        in
          if override == null
          then s.enabled
          else override;
      })
      valid);
in {
  options.modules.ai.registry = {
    mcpServers = mkOption {
      default = {};
      description = ''
        Canonical MCP server definitions, keyed by the server name agents see.
        A provider registers its own server inside its enable guard.
      '';
      type = types.attrsOf (types.submodule {
        options = {
          transport = mkOption {
            type = types.enum ["stdio" "http"];
            default = "stdio";
            description = "How agents reach the server.";
          };
          command = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Executable of a `stdio` server.";
          };
          args = mkOption {
            type = types.listOf (types.either types.str types.path);
            default = [];
            description = "Arguments of a `stdio` server.";
          };
          url = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Endpoint of an `http` server.";
          };
          env = mkOption {
            type = types.listOf types.str;
            default = [];
            description = ''
              Names of runtime environment variables the server needs. Only
              names: values never enter the Nix store.
            '';
          };
          enabled = mkOption {
            type = types.bool;
            default = true;
            description = "Whether agents start the server without opting in.";
          };
          agents = mkOption {
            default = {};
            description = "Per-agent overrides, keyed by agent name.";
            type = types.attrsOf (types.submodule {
              options.enabled = mkOption {
                type = types.nullOr types.bool;
                default = null;
                description = "Override of the server's `enabled` for this agent.";
              };
            });
          };
        };
      });
    };

    resolveMcp = mkOption {
      type = types.functionTo (types.attrsOf types.raw);
      readOnly = true;
      description = ''
        `resolveMcp <agent>` returns the valid servers with that agent's overrides
        applied, for the agent module to render in its native schema.
      '';
    };
  };

  config = {
    modules.ai.registry.resolveMcp = resolve;

    assertions = lib.optionals cfg.enable (map (message: {
        assertion = false;
        inherit message;
      })
      errors);
  };
}
