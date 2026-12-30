{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withoutPi = extend {modules.ai.agents.pi.enable = lib.mkForce false;};
  withoutClaude = extend {modules.ai.agents.claude-code.enable = lib.mkForce false;};
  withoutCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
  withoutOpenCode = extend {modules.ai.agents.opencode.enable = lib.mkForce false;};
  inherit (pkgs) atuin;
  hookCommand = "${lib.getExe atuin} hook codex";
  withHook = extend {
    modules.ai.agents.codex.hooks.PreToolUse = [
      {
        matcher = "^Bash$";
        hooks = [
          {
            type = "command";
            command = hookCommand;
          }
        ];
      }
    ];
  };
  matcherless = extend {
    modules.ai.agents.codex.hooks.UserPromptSubmit = [
      {
        matcher = "ignored";
        hooks = [
          {
            type = "command";
            command = "true";
            statusMessage = "Testing";
          }
        ];
      }
    ];
  };
  claudeEnv = c: c.programs.claude-code.settings.env or {};
in {
  systems = ["x86_64-linux"];
  assertions = {
    claudeExportsTraces = (claudeEnv cfg).OTEL_TRACES_EXPORTER == "otlp" && (claudeEnv cfg).CLAUDE_CODE_ENHANCED_TELEMETRY_BETA == "1";
    claudeContentIsOptOut = (claudeEnv cfg).OTEL_LOG_USER_PROMPTS == "0" && (claudeEnv cfg).OTEL_LOG_TOOL_DETAILS == "0" && (claudeEnv cfg).OTEL_LOG_TOOL_CONTENT == "0";
    claudeDoesNotDependOnPi = claudeEnv withoutPi == claudeEnv cfg;
    codexDoesNotDependOnPi = withoutPi.home.file.".codex/nix-config.toml".source == cfg.home.file.".codex/nix-config.toml".source;
    openCodeDoesNotDependOnPi = withoutPi.programs.opencode.package == cfg.programs.opencode.package;
    disablingClaudeRemovesTelemetry = claudeEnv withoutClaude == {};
    disablingCodexRemovesConfig = !(withoutCodex.home.file ? ".codex/nix-config.toml");
    hookWritesFile = withHook.home.file ? ".codex/hooks.json";
    noHooksNoFile = !(cfg.home.file ? ".codex/hooks.json") || cfg.modules.ai.agents.codex.hooks != {};
    disablingOpenCodeRemovesService = !(withoutOpenCode.systemd.user.services ? opencode-web);
  };
  checks = {
    workflowCatalog = pkgs.runCommand "codex-workflow-catalog" {nativeBuildInputs = [cfg.modules.ai.agents.codex.package (pkgs.python3.withPackages (ps: [ps.pyyaml]))];} ''
      export HOME="$PWD/home" CODEX_HOME="$PWD/home/.codex"
      root="$HOME/.agents/skills"
      mkdir -p "$root" "$CODEX_HOME"
      cp ${cfg.home.file.".codex/nix-config.toml".source} "$CODEX_HOME/config.toml"
      ${lib.concatMapStringsSep "\n" (name: ''
        ln -s ${cfg.home.file.".agents/skills/${name}".source} "$root/${name}"
      '') (lib.mapAttrsToList (_: skill: skill.name) cfg.modules.ai.registry.skills)}
      codex debug prompt-input | python3 ${./check-catalog.py} "$root"
      touch "$out"
    '';
    exporterConfig = pkgs.runCommand "agent-telemetry-exporter-config" {nativeBuildInputs = [pkgs.python3];} ''
      python3 - ${cfg.home.file.".codex/nix-config.toml".source} <<'PY'
      import sys
      import tomllib

      with open(sys.argv[1], "rb") as source:
          otel = tomllib.load(source)["otel"]
      for key, signal in [("exporter", "logs"), ("trace_exporter", "traces"), ("metrics_exporter", "metrics")]:
          exporter = otel[key]["otlp-http"]
          assert exporter["endpoint"] == f"http://127.0.0.1:4318/v1/{signal}"
          assert exporter["protocol"] == "binary"
      assert otel["log_user_prompt"] is False
      PY
      grep -q 'OTEL_EXPORTER_OTLP_ENDPOINT' ${cfg.programs.opencode.package}/bin/opencode2
      grep -q 'http://127.0.0.1:4318' ${cfg.programs.opencode.package}/bin/opencode2
      touch "$out"
    '';
    # Codex leaves the unsupported matcher out of the hash, and keeps statusMessage.
    matcherlessHookTrust = pkgs.runCommand "codex-matcherless-hook-trust" {} ''
      grep -q '${builtins.hashString "sha256" ''{"event_name":"user_prompt_submit","hooks":[{"async":false,"command":"true","statusMessage":"Testing","timeout":600,"type":"command"}]}''}' \
        ${matcherless.home.file.".codex/nix-config.toml".source}
      touch "$out"
    '';
    hookTrust = pkgs.runCommand "codex-hook-trust" {nativeBuildInputs = [atuin pkgs.python3];} ''
      export HOME="$PWD/home"
      mkdir -p "$HOME"
      # The trust hash must be the one atuin's own installer records for Codex.
      atuin setup --only --agent-history --agents codex >/dev/null
      python3 - ${withHook.home.file.".codex/nix-config.toml".source} "$HOME/.codex/config.toml" "$HOME/.codex/hooks.json" ${withHook.home.file.".codex/hooks.json".source} <<'PY'
      import json
      import sys
      import tomllib

      def trusted(path, suffix):
          with open(path, "rb") as source:
              state = tomllib.load(source)["hooks"]["state"]
          return {k.split(":", 1)[1]: v["trusted_hash"] for k, v in state.items() if k.endswith(suffix)}

      nix = trusted(sys.argv[1], ":pre_tool_use:0:0")
      theirs = trusted(sys.argv[2], ":pre_tool_use:0:0")
      their_group = json.load(open(sys.argv[3]))["hooks"]["PreToolUse"][0]
      command = their_group["hooks"][0]["command"]
      expected_command = json.load(open(sys.argv[4]))["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
      assert command.endswith("atuin hook codex") and expected_command.endswith("atuin hook codex")
      assert list(nix) == list(theirs) == ["pre_tool_use:0:0"], (nix, theirs)
      # Same command path (the Nix store atuin) gives the same hash.
      import hashlib
      h = hashlib.sha256(json.dumps({"event_name": "pre_tool_use", "hooks": [{"async": False, "command": expected_command, "timeout": 600, "type": "command"}], "matcher": "^Bash$"}, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
      assert nix["pre_tool_use:0:0"] == "sha256:" + h
      h = hashlib.sha256(json.dumps({"event_name": "pre_tool_use", "hooks": [{"async": False, "command": command, "timeout": 600, "type": "command"}], "matcher": their_group["matcher"]}, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
      assert theirs["pre_tool_use:0:0"] == "sha256:" + h
      PY
      touch "$out"
    '';
  };
}
