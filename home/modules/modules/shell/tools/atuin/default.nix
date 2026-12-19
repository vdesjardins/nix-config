{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.atuin;
  atuin = lib.getExe config.programs.atuin.package;
  has = agent: builtins.elem agent cfg.agentHistory.agents;
  hasMcp = agent: builtins.elem agent cfg.mcp.agents;

  hookCommand = agent: {
    type = "command";
    command = "${atuin} hook ${agent}";
  };
  hookGroup = agent: matcher: {
    inherit matcher;
    hooks = [(hookCommand agent)];
  };
  bashHooks = agent: events:
    lib.genAttrs events (_: [(hookGroup agent "^Bash$")])
    // {SessionStart = [(hookGroup agent ".*")];};

  codexHooks = {
    SessionStart = [(hookGroup "codex" ".*")];
    PreToolUse = [(hookGroup "codex" "^Bash$")];
    PostToolUse = [(hookGroup "codex" "^Bash$")];
  };

  # Extensions ship in atuin's source; the installer rewrites the binary name
  # to an absolute path because agents may start without the shell PATH.
  # opencode 2 loads a default-exported plugin, which only the v2 file has.
  harnessFile = name: file:
    pkgs.runCommand "atuin-${name}.ts" {
      src = "${config.programs.atuin.package.src}/crates/atuin-common/res/harnesstools/${file}";
    } ''
      substitute "$src" "$out" \
        --replace-fail 'const ATUIN = "atuin";' 'const ATUIN = "${atuin}";'
    '';
in {
  options.modules.shell.tools.atuin = {
    enable = lib.mkEnableOption "atuin - shell history search";
    enableZshIntegration = lib.mkEnableOption "zsh integration" // {default = true;};
    enableNushellIntegration = lib.mkEnableOption "nushell integration" // {default = true;};
    enableDaemon = lib.mkEnableOption "atuin daemon for history syncing" // {default = false;};
    agentHistory.agents = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["claude-code" "codex" "opencode" "pi"]);
      default = ["claude-code" "codex" "opencode" "pi"];
      description = ''
        Coding agents whose shell commands are recorded in atuin history,
        tagged with the agent as author. Replaces `atuin setup --only
        --agent-history`; interactive search hides them by default.
      '';
    };
    mcp.agents = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["claude-code" "codex" "opencode" "pi"]);
      default = ["claude-code" "codex" "opencode" "pi"];
      description = ''
        Coding agents connected to atuin's MCP server (`atuin mcp`), so they
        can search shell history. Replaces `atuin setup --only --mcp`. Commands
        recorded by agents are included unless filtered by author.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # NOTE: After first apply, import existing zsh history with:
    #   atuin import zsh
    # This will populate atuin's database with all existing commands,
    # enabling immediate history search with timestamps and metadata.
    # History limit is set to 50,000 to match zsh capability.

    modules.ai.agents.opencode.mcpServers = lib.mkIf (hasMcp "opencode") {
      atuin = {
        type = "local";
        command = [atuin "mcp"];
      };
    };

    programs.atuin = {
      enable = true;
      inherit (cfg) enableZshIntegration enableNushellIntegration;

      # Theme settings - Tokyo Night Night with exact hex colors
      # Palette mapping:
      # - AlertError: #db4b4b (bright red for critical alerts)
      # - AlertWarn: #e0af68 (golden yellow for warnings)
      # - AlertInfo: #2ac3de (bright cyan-blue for info messages)
      # - Base: #c0caf5 (light lavender for default text)
      # - Guidance: #bb9af7 (bright lavender-purple for guide text)
      # - Annotation: #9ece6a (bright lime green for metadata)
      # - Important: #7dcfff (bright cyan for highlights)
      themes = {
        tokyo-night = {
          theme = {
            name = "tokyo-night";
          };
          colors = {
            AlertError = "#db4b4b";
            AlertWarn = "#e0af68";
            AlertInfo = "#2ac3de";
            Base = "#c0caf5";
            Guidance = "#bb9af7";
            Annotation = "#9ece6a";
            Important = "#7dcfff";
          };
        };
      };

      settings = {
        # General settings
        search_mode = "fuzzy";
        filter_mode = "global";
        filter_mode_shell_up_arrow = "session";
        stats = {
          common_prefix_len = 5;
          max_seconds = 3;
        };

        # UI settings
        show_preview = true;
        show_tabs = true;
        compact = false;
        invert = true;
        inline_height = 20;

        theme.name = "tokyo-night";

        # Sync settings (if daemon is enabled via programs.atuin.daemon.enable)
        sync = {
          enabled = cfg.enableDaemon;
          records_enabled = true;
          key_path = "${config.home.homeDirectory}/.local/share/atuin/key";
          crypt_key_path = "${config.home.homeDirectory}/.local/share/atuin/crypt_key";
          auto_sync = true;
          sync_frequency = "5m";
          db_path = "${config.home.homeDirectory}/.local/share/atuin/history.db";
        };

        # History settings
        # Synced with zsh history limit (30,000 base + buffer for atuin's efficiency)
        history_limit = 50000;
        # Filter out commands that shouldn't be indexed:
        # - "^\\s": Commands starting with whitespace (typically hidden)
        # - "^exit": Exit command (rarely useful to track)
        # NOTE: 'cd' commands are NOT filtered - they sync across machines
        history_filter = [
          "^\\s"
          "^exit"
        ];
      };

      # Enable daemon using upstream home-manager implementation
      # Automatically handles both systemd (Linux) and launchd (macOS)
      daemon = lib.mkIf cfg.enableDaemon {
        enable = true;
        logLevel = null; # Set to "debug", "info", "warn", "error", or "trace" for logging
      };
    };

    modules.ai.agents = {
      claude-code.settings.hooks = lib.mkIf (has "claude-code") (bashHooks "claude-code" [
        "PreToolUse"
        "PostToolUse"
        "PostToolUseFailure"
      ]);
      codex.hooks = lib.mkIf (has "codex") codexHooks;
      pi.extensions."atuin.ts" = lib.mkIf (has "pi") (harnessFile "pi" "pi/atuin.ts");
      opencode.plugins."atuin.ts" = lib.mkIf (has "opencode") (harnessFile "opencode" "opencode/atuin.v2.ts");

      claude-code.mcpServers = lib.mkIf (hasMcp "claude-code") {
        atuin = {
          type = "stdio";
          command = atuin;
          args = ["mcp"];
        };
      };
      codex.mcpServers = lib.mkIf (hasMcp "codex") {
        atuin = {
          command = atuin;
          args = ["mcp"];
        };
      };
      pi.mcpServers = lib.mkIf (hasMcp "pi") {
        atuin = {
          command = atuin;
          args = ["mcp"];
        };
      };
    };
  };
}
