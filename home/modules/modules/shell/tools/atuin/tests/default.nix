{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  # Installed integration on a real host. Rex also registers agent hooks; these
  # assertions are about atuin's alone.
  cfg =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [{modules.shell.tools.rex.agents.hooks = lib.mkForce [];}];
    }).config;
  agents = cfg.modules.ai.agents;
  atuin = lib.getExe cfg.programs.atuin.package;

  # Selection and disable rules use only the participating modules: every variant
  # of a full host costs a whole home evaluation.
  root = ../../../..;
  agentNames = ["claude-code" "codex" "opencode" "pi"];
  fixture = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inherit (flake) inputs;
      my-packages = flake.packages.${system};
    };
    modules =
      map (name: root + "/ai/agents/${name}") agentNames
      ++ [
        (root + "/ai/registry")
        (root + "/ai/tools/diagnose-crash")
        (root + "/shell/nushell")
        (root + "/shell/tools/atuin")
        {
          home = {
            username = "atuin-test";
            homeDirectory = "/home/atuin-test";
            stateVersion = "24.11";
          };
          modules = {
            ai.agents = lib.genAttrs agentNames (_: {enable = true;});
            shell.tools.atuin.enable = true;
          };
        }
      ];
  };
  variant = settings: (fixture.extendModules {modules = [settings];}).config;
  atuinVariant = settings: variant {modules.shell.tools.atuin = settings;};

  enabled = fixture.config;
  disabled = atuinVariant {enable = lib.mkForce false;};
  withoutAgents = variant {modules.ai.agents = lib.genAttrs agentNames (_: {enable = lib.mkForce false;});};
  # A different agent per selector shows each is honoured on its own.
  selected = atuinVariant {
    agentHistory.agents = ["pi"];
    historyPicker.agents = ["opencode"];
    mcp.agents = ["codex"];
  };
  withoutThreads = atuinVariant {threads.enable = false;};
  daemonWithoutThreads = atuinVariant {
    threads.enable = false;
    enableDaemon = true;
  };

  hasDaemon = c:
    c.programs.atuin.daemon.enable
    && c.systemd.user.services ? atuin-daemon
    && c.systemd.user.sockets ? atuin-daemon;
  noDaemon = c:
    !c.programs.atuin.daemon.enable
    && !(c.systemd.user.services ? atuin-daemon)
    && !(c.systemd.user.sockets ? atuin-daemon);
  threadsEnabled = c: c.programs.atuin.settings.threads.enabled or false;
  threadsAliases = c: map (shell: c.programs.${shell}.shellAliases.atr or null) ["bash" "zsh" "nushell"];

  # Which agents got each contribution.
  hooked = c:
    lib.optional (c.modules.ai.agents.claude-code.settings ? hooks) "claude-code"
    ++ lib.optional (c.modules.ai.agents.codex.hooks != {}) "codex"
    ++ lib.optional (c.modules.ai.agents.opencode.plugins ? "atuin.ts") "opencode"
    ++ lib.optional (c.modules.ai.agents.pi.extensions ? "atuin.ts") "pi";
  pickers = c:
    lib.optional (c.modules.ai.agents.opencode.plugins ? "atuin-history/tui.ts") "opencode"
    ++ lib.optional (c.modules.ai.agents.pi.extensions ? "atuin-history-picker.ts") "pi";
  mcpClients = c:
    lib.optional (c.modules.ai.agents.claude-code.mcpServers ? atuin) "claude-code"
    ++ lib.optional (c.modules.ai.agents.codex.mcpServers ? atuin) "codex"
    ++ lib.optional (c.programs.opencode.settings.mcp or {} ? atuin) "opencode"
    ++ lib.optional (c.modules.ai.agents.pi.mcpServers ? atuin) "pi";
  renameKey = c: c.modules.ai.agents.pi.keybindings."app.session.rename" or null;
in {
  systems = ["x86_64-linux"];
  assertions = {
    # Installed on the host.
    agentsRegistered = hooked cfg == agentNames && pickers cfg == ["opencode" "pi"] && mcpClients cfg == agentNames;
    enabledAgentsInstallHooks =
      cfg.home.file ? ".codex/hooks.json"
      && cfg.home.file ? ".pi/agent/extensions/atuin.ts"
      && cfg.home.file ? ".pi/agent/extensions/atuin-history-picker.ts"
      && cfg.xdg.configFile ? "opencode/plugins/atuin.ts"
      && cfg.xdg.configFile ? "opencode/plugins/atuin-history/tui.ts";
    piRenameKeybindingRebound = renameKey cfg == "alt+r";
    # The command in every Claude hook is the store path, never a bare name.
    commandsAreAbsolute = lib.all (group: lib.all (h: lib.hasPrefix "/nix/store/" h.command) group.hooks) (lib.concatLists (lib.attrValues agents.claude-code.settings.hooks));
    mcpCommandsAreAbsolute = lib.all (c: lib.hasPrefix "/nix/store/" c) [agents.claude-code.mcpServers.atuin.command agents.codex.mcpServers.atuin.command agents.pi.mcpServers.atuin.command (lib.head cfg.programs.opencode.settings.mcp.atuin.command)];
    threadsAndDaemonEnabledByDefault =
      threadsEnabled cfg
      && (cfg.programs.atuin.settings.threads.capture_tools or false)
      && (cfg.programs.atuin.settings.daemon.enabled or false)
      && hasDaemon cfg;
    threadsAliasRegistered = threadsAliases cfg == lib.replicate 3 "atuin threads resume";

    # Selection rules.
    agentSelectionIsHonoured = hooked selected == ["pi"];
    pickerSelectionIsHonoured = pickers selected == ["opencode"] && renameKey selected == null;
    mcpSelectionIsHonoured = mcpClients selected == ["codex"];

    disablingThreadsDropsDaemonAndAlias =
      !(threadsEnabled withoutThreads)
      && noDaemon withoutThreads
      && threadsAliases withoutThreads == [null null null];
    enableDaemonWorksWithoutThreads = !(threadsEnabled daemonWithoutThreads) && hasDaemon daemonWithoutThreads;

    # Disable cleanup and independence.
    disablingAtuinUnregistersEverything =
      hooked disabled
      == []
      && pickers disabled == []
      && mcpClients disabled == []
      && renameKey disabled == null
      && noDaemon disabled
      && threadsAliases disabled == [null null null]
      && !(disabled.home.file ? ".codex/hooks.json");
    disablingAgentsKeepsAtuin =
      withoutAgents.programs.atuin.enable
      && !(withoutAgents.home.file ? ".codex/hooks.json")
      && !(withoutAgents.home.file ? ".pi/agent/extensions/atuin.ts")
      && !(withoutAgents.home.file ? ".pi/agent/extensions/atuin-history-picker.ts")
      && !(withoutAgents.xdg.configFile ? "opencode/plugins/atuin.ts")
      && !(withoutAgents.xdg.configFile ? "opencode/plugins/atuin-history/tui.ts");
  };

  checks = {
    noCodexScar = pkgs.runCommand "atuin-disabled-codex-config" {} ''
      ! grep -q 'hooks' ${disabled.home.file.".codex/nix-config.toml".source}
      grep -q 'hooks' ${enabled.home.file.".codex/nix-config.toml".source}
      touch "$out"
    '';

    runtime = pkgs.runCommand "atuin-agent-history" {nativeBuildInputs = [cfg.programs.atuin.package];} ''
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

    historyPicker =
      pkgs.runCommand "atuin-history-picker" {
        nativeBuildInputs = [pkgs.nodejs pkgs.python3 cfg.programs.atuin.package];
      } ''
        grep -q 'const PICKER = "/nix/store/.*-atuin-prompt-picker";' ${cfg.home.file.".pi/agent/extensions/atuin-history-picker.ts".source}
        grep -q 'const PICKER = "/nix/store/.*-atuin-prompt-picker";' ${cfg.xdg.configFile."opencode/plugins/atuin-history/tui.ts".source}
        grep -q '^export default { id: "atuin-history", setup };' ${cfg.xdg.configFile."opencode/plugins/atuin-history/tui.ts".source}

        PI_PICKER_PATH=${cfg.home.file.".pi/agent/extensions/atuin-history-picker.ts".source} \
        OPENCODE_PICKER_PATH=${cfg.xdg.configFile."opencode/plugins/atuin-history/tui.ts".source} \
          node --test ${./history-picker.test.mjs}

        # Verify prompt-history-picker syncs AI prompts from all agent stores
        # into its dedicated DB and never mixes in shell command history.
        export HOME="$PWD/home"
        export XDG_STATE_HOME="$HOME/.local/state"
        export ATUIN_SESSION=0123456789abcdef0123456789abcdef
        mkdir -p \
          "$HOME/.pi/agent/sessions/s1" \
          "$HOME/.claude" \
          "$HOME/.codex" \
          "$HOME/.gemini/antigravity-cli" \
          "$XDG_STATE_HOME/opencode" \
          "$PWD/shell-cfg" "$PWD/shell-data" \
          "$PWD/prompt-cfg" "$PWD/prompt-data"

        # Seed shell history in a separate DB — must NOT appear in AI prompt search.
        ATUIN_CONFIG_DIR="$PWD/shell-cfg" ATUIN_DATA_DIR="$PWD/shell-data" atuin history list >/dev/null || true
        shell_id="$(ATUIN_CONFIG_DIR="$PWD/shell-cfg" ATUIN_DATA_DIR="$PWD/shell-data" atuin history start -- echo shell-only-command)"
        ATUIN_CONFIG_DIR="$PWD/shell-cfg" ATUIN_DATA_DIR="$PWD/shell-data" atuin history end "$shell_id" --exit 0

        # Seed fake agent prompt histories.
        printf '%s\n%s\n' \
          '{"type":"session","cwd":"/tmp/proj","timestamp":"2026-12-20T00:00:00Z"}' \
          '{"type":"message","timestamp":"2026-12-20T00:00:01Z","message":{"role":"user","content":[{"type":"text","text":"pi prompt entry"}]}}' \
          > "$HOME/.pi/agent/sessions/s1/session.jsonl"
        printf '%s\n' '{"text":"opencode prompt entry"}' > "$XDG_STATE_HOME/opencode/prompt-history.jsonl"
        printf '%s\n' '{"display":"claude prompt entry","project":"/tmp/proj","timestamp":1797700000000}' > "$HOME/.claude/history.jsonl"
        printf '%s\n' '{"text":"codex prompt entry","ts":1797700001}' > "$HOME/.codex/history.jsonl"
        printf '%s\n' '{"display":"agy prompt entry","workspace":"/tmp/proj","timestamp":1797700002000}' > "$HOME/.gemini/antigravity-cli/history.jsonl"

        cat > "$PWD/prompt-cfg/config.toml" <<EOF
        db_path = "$PWD/prompt-data/agent-prompts.db"
        key_path = "$PWD/prompt-data/prompt-key"
        session_path = "$PWD/prompt-data/prompt-session"
        search_mode = "fuzzy"
        filter_mode = "global"
        history_filter = []
        [sync]
        records = false
        auto_sync = false
        EOF

        picker_bin="$(sed -n 's/^const PICKER = "\(.*\)";$/\1/p' ${cfg.home.file.".pi/agent/extensions/atuin-history-picker.ts".source})"
        prompt_cfg_dir="$(sed -n 's/^PROMPT_CONFIG_DIR = os.environ.get("ATUIN_PROMPT_CONFIG_DIR", "\(.*\)")$/\1/p' "$picker_bin")"
        grep -q '^style = "compact"$' "$prompt_cfg_dir/config.toml"
        grep -q '^inline_height = 15$' "$prompt_cfg_dir/config.toml"
        grep -q '^invert = true$' "$prompt_cfg_dir/config.toml"

        export ATUIN_PROMPT_CONFIG_DIR="$PWD/prompt-cfg"
        export ATUIN_PROMPT_DB_PATH="$PWD/prompt-data/agent-prompts.db"

        "$picker_bin" pick --sync-only
        printf '%s' 'live recorded pi prompt' | "$picker_bin" record --agent pi --cwd /tmp/proj

        prompts="$(ATUIN_CONFIG_DIR="$PWD/prompt-cfg" ATUIN_DATA_DIR="$PWD/prompt-data" atuin search --cmd-only -- "")"
        printf '%s\n' "$prompts" | grep -q 'pi prompt entry'
        printf '%s\n' "$prompts" | grep -q 'opencode prompt entry'
        printf '%s\n' "$prompts" | grep -q 'claude prompt entry'
        printf '%s\n' "$prompts" | grep -q 'codex prompt entry'
        printf '%s\n' "$prompts" | grep -q 'agy prompt entry'
        printf '%s\n' "$prompts" | grep -q 'live recorded pi prompt'
        ! printf '%s\n' "$prompts" | grep -q 'shell-only-command'

        touch "$out"
      '';

    threads =
      pkgs.runCommand "atuin-threads" {
        nativeBuildInputs = [cfg.programs.atuin.package pkgs.python3];
      } ''
        export HOME="$PWD/home"
        export ATUIN_CONFIG_DIR="$PWD/cfg"
        export ATUIN_DATA_DIR="$PWD/data"
        mkdir -p "$HOME" "$ATUIN_CONFIG_DIR" "$ATUIN_DATA_DIR" "$PWD/bin"
        printf '#!/bin/sh\nexit 0\n' > "$PWD/bin/claude"
        chmod +x "$PWD/bin/claude"
        export PATH="$PWD/bin:$PATH"

        install -m 644 ${cfg.xdg.configFile."atuin/config.toml".source} "$ATUIN_CONFIG_DIR/config.toml"
        doctor_out="$(atuin doctor 2>&1 || true)"
        ! printf '%s\n' "$doctor_out" | grep -q 'unrecognized settings'
        atuin init zsh | grep -q "bindkey -M emacs '\^T' atuin-ai-resume"

        python3 - "$ATUIN_CONFIG_DIR/config.toml" "$ATUIN_DATA_DIR" <<'PY'
        import pathlib, re, sys
        cfg_path = pathlib.Path(sys.argv[1])
        data_dir = sys.argv[2]
        text = cfg_path.read_text()
        text = re.sub(r'^db_path = .*$', f'db_path = "{data_dir}/history.db"', text, flags=re.M)
        text = re.sub(r'^key_path = .*$', f'key_path = "{data_dir}/key"', text, flags=re.M)
        text = re.sub(r'^auto_sync = .*$', 'auto_sync = false', text, flags=re.M)
        text = re.sub(r'^systemd_socket = true$', 'systemd_socket = false', text, flags=re.M)
        text = re.sub(
            r'^\[daemon\]$',
            f'[daemon]\nsocket_path = "{data_dir}/atuin.sock"\npidfile_path = "{data_dir}/atuin.pid"',
            text,
            count=1,
            flags=re.M,
        )
        text = f'record_store_path = "{data_dir}/records.db"\n' + text
        cfg_path.write_text(text)
        PY

        atuin daemon start > daemon.log 2>&1 &
        daemon_pid=$!
        trap 'kill "$daemon_pid" 2>/dev/null || true' EXIT
        for _ in $(seq 1 50); do
          [ -S "$ATUIN_DATA_DIR/atuin.sock" ] && break
          sleep 0.1
        done
        [ -S "$ATUIN_DATA_DIR/atuin.sock" ]

        atuin daemon status | grep -q 'Healthy:  true'

        printf '%s\n' \
          '{"v":1,"id":"m1","role":"user","time":"2026-12-20T12:00:00Z","cwd":"/tmp","content":[{"type":"text","text":"verify atuin threads client lookup"}]}' \
          '{"v":1,"id":"m2","parent":"m1","role":"assistant","time":"2026-12-20T12:00:05Z","cwd":"/tmp","content":[{"type":"text","text":"Thread lookup succeeded."}]}' \
          | atuin threads push --harness claude-code --session test-thread-1

        atuin threads list | grep -q 'verify atuin threads client lookup'
        atuin threads search 'threads client lookup' | grep -q 'verify atuin threads client lookup'
        atuin threads show latest | grep -q 'Thread lookup succeeded.'
        atuin resume --print test-thread-1 | grep -q 'claude --resume test-thread-1'

        bash -c '
          shopt -s expand_aliases
          source "$1"
          atr --print test-thread-1 | grep -q "claude --resume test-thread-1"
        ' _ ${cfg.home.file.".bash_aliases".source}

        touch "$out"
      '';
  };
}
