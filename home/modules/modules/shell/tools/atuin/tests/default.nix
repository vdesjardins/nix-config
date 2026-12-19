{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  extend = module: (home.extendModules {modules = [module];}).config;
  cfg = home.config;
  agents = cfg.modules.ai.agents;
  atuin = lib.getExe cfg.programs.atuin.package;

  withoutAtuin = extend {modules.shell.tools.atuin.enable = lib.mkForce false;};
  onlyPi = extend {modules.shell.tools.atuin.agentHistory.agents = lib.mkForce ["pi"];};
  onlyCodexMcp = extend {modules.shell.tools.atuin.mcp.agents = lib.mkForce ["codex"];};
  withoutClaude = extend {modules.ai.agents.claude-code.enable = lib.mkForce false;};
  withoutPi = extend {modules.ai.agents.pi.enable = lib.mkForce false;};
  withoutOpenCode = extend {modules.ai.agents.opencode.enable = lib.mkForce false;};
  withoutCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
in {
  systems = ["x86_64-linux"];
  assertions = {
    claudeHooksRegistered = (agents.claude-code.settings.hooks.PreToolUse or []) != [];
    codexHooksRegistered = agents.codex.hooks ? PreToolUse;
    opencodePluginRegistered = agents.opencode.plugins ? "atuin.ts";
    piExtensionRegistered = agents.pi.extensions ? "atuin.ts";
    # The command in every Claude hook is the store path, never a bare name.
    commandsAreAbsolute = lib.all (group: lib.all (h: lib.hasPrefix "/nix/store/" h.command) group.hooks) (lib.concatLists (lib.attrValues agents.claude-code.settings.hooks));

    disablingAtuinUnregistersEverything = !(withoutAtuin.modules.ai.agents.claude-code.settings ? hooks) && withoutAtuin.modules.ai.agents.codex.hooks == {} && withoutAtuin.modules.ai.agents.opencode.plugins == {} && !(withoutAtuin.modules.ai.agents.pi.extensions ? "atuin.ts");
    agentSelectionIsHonoured = !(onlyPi.modules.ai.agents.claude-code.settings ? hooks) && onlyPi.modules.ai.agents.codex.hooks == {} && onlyPi.modules.ai.agents.pi.extensions ? "atuin.ts";
    disablingAgentsKeepsAtuin = withoutClaude.programs.atuin.enable && withoutPi.programs.atuin.enable && withoutCodex.programs.atuin.enable;
    disabledAgentsDropHooks = !(withoutCodex.home.file ? ".codex/hooks.json") && !(withoutPi.home.file ? ".pi/agent/extensions/atuin.ts");
    disablingAtuinLeavesNoCodexHooksFile = !(withoutAtuin.home.file ? ".codex/hooks.json");
    disablingOpenCodeDropsPlugin = !(withoutOpenCode.xdg.configFile ? "opencode/plugins/atuin.ts") && withoutOpenCode.programs.atuin.enable;
    mcpRegisteredForAllAgents = agents.claude-code.mcpServers ? atuin && agents.codex.mcpServers ? atuin && agents.pi.mcpServers ? atuin && cfg.programs.opencode.settings.mcp ? atuin;
    mcpCommandsAreAbsolute = lib.all (c: lib.hasPrefix "/nix/store/" c) [agents.claude-code.mcpServers.atuin.command agents.codex.mcpServers.atuin.command agents.pi.mcpServers.atuin.command (lib.head cfg.programs.opencode.settings.mcp.atuin.command)];
    disablingAtuinUnregistersMcp = !(withoutAtuin.modules.ai.agents.claude-code.mcpServers ? atuin) && !(withoutAtuin.modules.ai.agents.codex.mcpServers ? atuin) && !(withoutAtuin.modules.ai.agents.pi.mcpServers ? atuin) && !(withoutAtuin.programs.opencode.settings.mcp ? atuin);
    mcpSelectionIsHonoured = onlyCodexMcp.modules.ai.agents.codex.mcpServers ? atuin && !(onlyCodexMcp.modules.ai.agents.claude-code.mcpServers ? atuin) && !(onlyCodexMcp.modules.ai.agents.pi.mcpServers ? atuin) && !(onlyCodexMcp.programs.opencode.settings.mcp ? atuin) && onlyCodexMcp.modules.ai.agents.claude-code.settings.hooks != {};
    mcpIndependentOfHistory = (extend {modules.shell.tools.atuin.agentHistory.agents = lib.mkForce [];}).modules.ai.agents.codex.mcpServers ? atuin;
    enabledAgentsInstallHooks = cfg.home.file ? ".codex/hooks.json" && cfg.home.file ? ".pi/agent/extensions/atuin.ts" && cfg.xdg.configFile ? "opencode/plugins/atuin.ts";
  };

  checks.noCodexScar = pkgs.runCommand "atuin-disabled-codex-config" {} ''
    ! grep -q 'hooks' ${withoutAtuin.home.file.".codex/nix-config.toml".source}
    grep -q 'hooks' ${cfg.home.file.".codex/nix-config.toml".source}
    touch "$out"
  '';

  checks.runtime = pkgs.runCommand "atuin-agent-history" {nativeBuildInputs = [cfg.programs.atuin.package];} ''
    export ATUIN_SESSION=0123456789abcdef0123456789abcdef HOME="$PWD/home" ATUIN_CONFIG_DIR="$PWD/cfg" ATUIN_DATA_DIR="$PWD/data"
    mkdir -p "$HOME" "$ATUIN_CONFIG_DIR" "$ATUIN_DATA_DIR"

    # opencode 2 loads only the default-exported plugin, with an absolute binary.
    grep -q '^export default { id: "atuin"' ${cfg.xdg.configFile."opencode/plugins/atuin.ts".source}
    grep -q 'const ATUIN = "${atuin}"' ${cfg.xdg.configFile."opencode/plugins/atuin.ts".source}
    grep -q 'const ATUIN_AUTHOR = "opencode"' ${cfg.xdg.configFile."opencode/plugins/atuin.ts".source}

    atuin history list >/dev/null || true

    # An agent-authored command is hidden from default search but listed under $all-agent.
    id="$(atuin history start --author pi --author-kind agent -- echo agent-cmd)"
    atuin history end "$id" --exit 0
    id="$(atuin history start -- echo user-cmd)"
    atuin history end "$id" --exit 0
    atuin search --cmd-only -- echo | grep -q user-cmd
    ! atuin search --cmd-only -- echo | grep -q agent-cmd
    atuin search --cmd-only --author '$all-agent' -- "" | grep -q agent-cmd

    # The MCP server speaks stdio and exposes search, with an authors filter that includes agents.
    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
      | timeout 20 atuin mcp > mcp.out || true
    grep -q '"authors"' mcp.out
    touch "$out"
  '';
}
