{
  flake,
  lib,
  ...
}: let
  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.raw;
        default = [];
      };
      home = {
        homeDirectory = lib.mkOption {type = lib.types.str;};
        activation = lib.mkOption {
          type = lib.types.attrsOf lib.types.raw;
          default = {};
        };
        file = lib.mkOption {type = lib.types.attrsOf lib.types.raw;};
      };
      xdg.configHome = lib.mkOption {type = lib.types.str;};
      xdg.configFile = lib.mkOption {type = lib.types.attrsOf lib.types.raw;};
    };
    config = {
      home.homeDirectory = "/home/test";
      xdg.configHome = "/home/test/.config";
    };
  };
  evaluate = extra: (lib.evalModules {modules = [stub ../. extra];}).config;
  register = mcpServers: {modules.ai.registry = {inherit mcpServers;};};
  failures = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
  resolve = c: c.modules.ai.registry.resolveMcp;

  sample = {
    local = {
      command = "local-mcp";
      enabled = false;
      agents.pi.enabled = true;
    };
    remote = {
      transport = "http";
      url = "https://example.invalid";
      agents.pi.enabled = false;
    };
  };
  composed = evaluate (register sample);
  disabled = evaluate {
    imports = [(register sample) {modules.ai.registry.enable = false;}];
  };
  invalid = evaluate (register {
    noCommand = {};
    noUrl.transport = "http";
    mixed = {
      command = "x";
      url = "https://example.invalid";
    };
    remoteArgs = {
      transport = "http";
      url = "https://example.invalid";
      args = ["x"];
    };
  });

  agents = ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"];
  home = flake.homeConfigurations."vince@v".extendModules {
    modules = [
      {
        modules = {
          ai.agents = lib.genAttrs agents (_: {enable = lib.mkForce true;});
          ai.mcp = lib.genAttrs ["exa" "fff" "grep-app"] (_: {enable = lib.mkForce true;});
          desktop.editors.nixvim.enable = lib.mkForce true;
        };
      }
    ];
  };
  extend = settings: (home.extendModules {modules = [settings];}).config;
  cfg = home.config;
  entries = c:
    lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "zaly"] (a: c.modules.ai.agents.${a}.mcpServers)
    // {
      opencode = c.programs.opencode.settings.mcp.servers or {};
      nixvim = c.modules.desktop.editors.nixvim.ai.mcpServers;
    };
  servers = entries cfg;
  withoutExa = entries (extend {modules.ai.mcp.exa.enable = lib.mkOverride 0 false;});
  withoutAgents = entries (extend {
    modules = {
      ai.agents = lib.genAttrs agents (_: {enable = lib.mkOverride 0 false;});
      desktop.editors.nixvim.enable = lib.mkOverride 0 false;
    };
  });
  withoutRegistry = entries (extend {modules.ai.registry.enable = false;});
  exa = lib.getExe cfg.modules.ai.mcp.exa.package;
in {
  assertions = {
    emptyByDefault = resolve (evaluate {}) "pi" == {} && failures (evaluate {}) == [];
    defaultsApply = !(resolve composed "codex").local.enabled && (resolve composed "codex").remote.enabled;
    agentOverridesWin = (resolve composed "pi").local.enabled && !(resolve composed "pi").remote.enabled;
    disablingRegistryHidesServers = resolve disabled "pi" == {};
    invalidServersRejected = lib.length (failures invalid) == 4 && resolve invalid "pi" == {};

    claudeSchema =
      servers.claude-code.exa
      == {
        type = "stdio";
        command = exa;
        args = [];
        enabled = false;
      }
      && servers.claude-code.grep-app.type == "http";
    codexSchema = servers.codex.exa.env_vars == ["EXA_API_KEY"] && servers.codex.grep-app ? url;
    antigravitySchema = servers.antigravity.exa.disabled && servers.antigravity.grep-app ? serverUrl && !(servers.antigravity.exa ? env);
    piSchema = servers.pi.exa.env.EXA_API_KEY == "\${EXA_API_KEY}" && !servers.pi.fff.enabled;
    zalySchema = servers.zaly.exa.env.EXA_API_KEY == "\${EXA_API_KEY}" && servers.zaly.fff.enabled;
    opencodeSchema =
      servers.opencode.exa
      == {
        type = "local";
        command = [exa];
        disabled = true;
        environment.EXA_API_KEY = "{env:EXA_API_KEY}";
      }
      && servers.opencode.grep-app.type == "remote";
    nixvimSchema =
      servers.nixvim.exa
      == {
        command = exa;
        env.EXA_API_KEY = "";
      };

    disablingServerRemovesItEverywhere = lib.all (s: !(s ? exa) && s ? grep-app) (lib.attrValues withoutExa);
    disabledConsumersReceiveNothing = lib.all (s: !(s ? exa) && !(s ? grep-app)) (lib.attrValues withoutAgents);
    disabledRegistryRendersNothing = lib.all (s: !(s ? exa) && !(s ? grep-app)) (lib.attrValues withoutRegistry);
  };
}
