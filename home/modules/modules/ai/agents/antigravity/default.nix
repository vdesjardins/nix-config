{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.antigravity;
  jsonFormat = pkgs.formats.json {};
  settingsFile = jsonFormat.generate "antigravity-settings.json" cfg.settings;
  agyWrapper = pkgs.writeShellScript "agy" ''
    exec "${cfg.package}/bin/agy" --add-dir "$(pwd -P)" "$@"
  '';
  wrappedPackage = pkgs.symlinkJoin {
    name = "${cfg.package.name}-wrapped";
    paths = [cfg.package];
    postBuild = ''
      rm "$out/bin/agy"
      ln -s "${agyWrapper}" "$out/bin/agy"
    '';
  };
  globalHooksFile = jsonFormat.generate "antigravity-global-hooks.json" cfg.globalHooks;
  otelHook = pkgs.writeShellScript "antigravity-otel-hook" ''
    exec ${lib.getExe pkgs.python3} ${./otel-hook.py}
  '';
  hookEntry = [
    {
      hooks = [
        {
          type = "command";
          command = toString otelHook;
          timeout = 5;
        }
      ];
    }
  ];
in {
  options.modules.ai.agents.antigravity = {
    enable = lib.mkEnableOption "Antigravity CLI AI agent";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli;
      description = "Antigravity CLI package from the pinned llm-agents input.";
    };
    settings = lib.mkOption {
      inherit (jsonFormat) type;
      default = {
        agentMode = "auto";
        toolPermission = "always-proceed";
      };
      description = "Settings merged into writable ~/.gemini/antigravity-cli/settings.json; Nix-managed fields win.";
    };
    globalHooks = lib.mkOption {
      inherit (jsonFormat) type;
      default = {};
      description = ''
        Named hooks merged into ~/.gemini/config/hooks.json, which other tools
        also write. Hooks dropped from this option are removed from the file.
      '';
    };
    mcpServers = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {};
      description = ''
        Native Antigravity MCP definitions contributed by each enabled MCP
        module. This Nix-managed file is shared with other Antigravity products.
        Credentials should be inherited from the runtime environment, not
        embedded in Nix expressions.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    modules.ai.agents.antigravity.mcpServers =
      lib.mapAttrs (_: server:
        {disabled = !server.enabled;}
        // (
          if server.transport == "http"
          then {serverUrl = server.url;}
          # Credentials and other session variables are inherited at runtime.
          else {inherit (server) command args;}
        ))
      (config.modules.ai.registry.resolveMcp "antigravity");

    home = {
      packages = [wrappedPackage];
      file = {
        ".gemini/config/mcp_config.json".text = builtins.toJSON {inherit (cfg) mcpServers;};
        ".gemini/antigravity-cli/hooks.json".text = builtins.toJSON {
          otel-telemetry = {
            PostToolUse = hookEntry;
            PostInvocation = hookEntry;
            Stop = hookEntry;
          };
        };
      };

      activation.antigravityGlobalHooks = lib.hm.dag.entryAfter ["writeBoundary"] ''
        if [ -z "''${DRY_RUN_CMD:-}" ]; then
          ${lib.getExe pkgs.bash} ${./merge-hooks.sh} ${lib.getExe pkgs.jq} ${globalHooksFile} \
            "${config.home.homeDirectory}/.gemini/config/hooks.json" \
            "${config.home.homeDirectory}/.gemini/config/nix-managed-hooks.json"
        fi
      '';

      activation.antigravitySettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
        if [ -z "''${DRY_RUN_CMD:-}" ]; then
          _dir="${config.home.homeDirectory}/.gemini/antigravity-cli"
          mkdir -p "$_dir"
          if [ -f "$_dir/settings.json" ]; then
            ${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$_dir/settings.json" "${settingsFile}" > "$_dir/settings.json.nix-tmp" &&
              mv "$_dir/settings.json.nix-tmp" "$_dir/settings.json"
          else
            install -m600 "${settingsFile}" "$_dir/settings.json"
          fi
        fi
      '';
    };

    modules.ai.registry.targets.antigravity = {
      base = "home";
      root = ".gemini/antigravity-cli/skills";
    };
  };
}
