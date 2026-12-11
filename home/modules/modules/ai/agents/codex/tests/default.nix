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
    disablingOpenCodeRemovesService = !(withoutOpenCode.systemd.user.services ? opencode-web);
  };
  checks.exporterConfig = pkgs.runCommand "agent-telemetry-exporter-config" {nativeBuildInputs = [pkgs.python3];} ''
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
}
