{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.atuin;
  daemonEnabled = cfg.enableDaemon || cfg.threads.enable;
  atuin = lib.getExe config.programs.atuin.package;
  has = agent: builtins.elem agent cfg.agentHistory.agents;
  hasMcp = agent: builtins.elem agent cfg.mcp.agents;
  hasPicker = agent: builtins.elem agent cfg.historyPicker.agents;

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

  toml = pkgs.formats.toml {};

  tokyoNightTheme = {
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

  # Dedicated Atuin config for AI prompt history so Ctrl+R at agent prompts
  # searches AI prompts (`agent-prompts.db`) rather than shell command history.
  promptAtuinConfigDir = pkgs.runCommand "atuin-prompt-config" {} ''
    mkdir -p "$out/themes"
    cp ${toml.generate "atuin-prompts-config.toml" {
      db_path = "${config.home.homeDirectory}/.local/share/atuin/agent-prompts.db";
      key_path = "${config.home.homeDirectory}/.local/share/atuin/prompt-key";
      session_path = "${config.home.homeDirectory}/.local/share/atuin/prompt-session";
      search_mode = "fuzzy";
      filter_mode = "global";
      style = "compact";
      invert = true;
      inline_height = 15;
      show_preview = true;
      max_preview_height = 2;
      show_tabs = false;
      show_help = false;
      history_filter = [];
      theme.name = "tokyo-night";
      sync = {
        records = false;
        auto_sync = false;
      };
    }} "$out/config.toml"
    cp ${toml.generate "tokyo-night.toml" tokyoNightTheme} "$out/themes/tokyo-night.toml"
  '';

  promptPicker =
    pkgs.runCommand "atuin-prompt-picker" {
      src = ./prompt-history-picker.py;
    } ''
      substitute "$src" "$out" \
        --replace-fail '#!/usr/bin/env python3' '#!${lib.getExe pkgs.python3}' \
        --replace-fail '@atuin@' '${atuin}' \
        --replace-fail '@promptConfigDir@' '${promptAtuinConfigDir}'
      chmod +x "$out"
    '';

  pickerFile = name: src:
    pkgs.runCommand "atuin-${name}.ts" {inherit src;} ''
      substitute "$src" "$out" \
        --replace-fail 'const PICKER = "atuin-prompt-picker";' 'const PICKER = "${promptPicker}";'
    '';

  inherit (cfg) sync;
  enroll = pkgs.writeShellApplication {
    name = "atuin-enroll";
    runtimeInputs = with pkgs; [coreutils gnused];
    text = ''
      export ATUIN_BIN=${lib.escapeShellArg atuin}
      export ATUIN_ENROLL_USERNAME=${lib.escapeShellArg sync.username}
      export ATUIN_ENROLL_ADDRESS=${lib.escapeShellArg sync.address}
      export ATUIN_ENROLL_PASSWORD_ENTRY=${lib.escapeShellArg sync.vault.passwordEntry}
      export ATUIN_ENROLL_KEY_ENTRY=${lib.escapeShellArg sync.vault.keyEntry}
      export ATUIN_ENROLL_IMPORT=${
        if sync.importExisting
        then "1"
        else "0"
      }
      : "''${ATUIN_ENROLL_PASSAGE:=${lib.getExe pkgs.passage}}"
      export ATUIN_ENROLL_PASSAGE
      : "''${PASSAGE_AGE:=${lib.getExe pkgs.rage}}"
      export PASSAGE_AGE
      ${builtins.readFile ./atuin-enroll.sh}
    '';
  };

  enrolledMarker = "${config.home.homeDirectory}/.local/share/atuin/.enrolled";
  enrollWarning = "atuin sync is enabled but this host is not enrolled; run atuin-enroll";

  threadAliases = lib.mkIf cfg.threads.enable {
    atr = "atuin threads resume";
  };
in {
  options.modules.shell.tools.atuin = {
    enable = lib.mkEnableOption "atuin - shell history search";
    enableZshIntegration = lib.mkEnableOption "zsh integration" // {default = true;};
    enableNushellIntegration = lib.mkEnableOption "nushell integration" // {default = true;};
    enableDaemon = lib.mkEnableOption "atuin daemon for history syncing" // {default = false;};
    sync = {
      enable = lib.mkEnableOption ''
        Atuin history sync with the private tailnet server. Opt in per host
        after data/privacy approval; hosts that do not enable it never contact
        a sync server (`auto_sync = false`)
      '';
      address = lib.mkOption {
        type = lib.types.strMatching "https://[^/]+";
        default = "https://atuin.cerberus-pollux.ts.net";
        description = ''
          Dedicated Atuin node's MagicDNS HTTPS address on the default port
          (443); never falcon's primary identity or an alternate port.
        '';
      };
      username = lib.mkOption {
        type = lib.types.str;
        default = "vince";
        description = "Account name on the sync server.";
      };
      vault = {
        passwordEntry = lib.mkOption {
          type = lib.types.str;
          default = "services/atuin/password";
          description = "Passage entry holding the sync account password.";
        };
        keyEntry = lib.mkOption {
          type = lib.types.str;
          default = "services/atuin/key";
          description = "Passage entry holding the escrowed Atuin encryption key.";
        };
      };
      importExisting = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Import existing shell history exactly once during `atuin-enroll`,
          before the first login, tracked by a marker beside the database.
        '';
      };
    };
    threads = {
      enable =
        lib.mkEnableOption "Atuin thread capture and resume (`atuin threads`, `atuin resume`, Ctrl+T)"
        // {default = true;};
      captureTools = lib.mkOption {
        type = lib.types.bool;
        default = !cfg.sync.enable;
        defaultText = lib.literalExpression "!config.modules.shell.tools.atuin.sync.enable";
        description = ''
          Also capture tool-call inputs and outputs in threads (secrets are
          redacted by Atuin). When false, only tool names are kept. Defaults
          to false on hosts that sync, so tool I/O never leaves the machine
          unless explicitly enabled.
        '';
      };
    };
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
    historyPicker.agents = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["opencode" "pi"]);
      default = ["opencode" "pi"];
      description = ''
        Interactive coding agents where Ctrl+R at the prompt opens the
        interactive Atuin history picker (`atuin search -i`) and inserts the
        selected entry without executing it. Claude Code already works
        natively; Codex, Antigravity CLI, and OpenClaw lack upstream TUI
        plugin/keybinding APIs (see README.md).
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

    home.packages = lib.optional sync.enable enroll;

    programs = {
      atuin = {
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
          tokyo-night = tokyoNightTheme;
        };

        settings = {
          search_mode = "fuzzy";
          filter_mode = "global";
          filter_mode_shell_up_key_binding = "session";

          show_preview = true;
          show_tabs = true;
          style = "full";
          invert = true;
          inline_height = 20;

          theme.name = "tokyo-night";

          db_path = "${config.home.homeDirectory}/.local/share/atuin/history.db";
          key_path = "${config.home.homeDirectory}/.local/share/atuin/key";
          auto_sync = sync.enable;
          sync_frequency = "5m";
          sync.mode = "full";

          sync_address = lib.mkIf sync.enable sync.address;

          threads = lib.mkIf cfg.threads.enable {
            enabled = true;
            capture_tools = cfg.threads.captureTools;
          };

          # Filter out commands that shouldn't be indexed:
          # - "^\\s": Commands starting with whitespace (typically hidden)
          # - "^exit": Exit command (rarely useful to track)
          # NOTE: 'cd' commands are NOT filtered - they sync across machines
          history_filter = [
            "^\\s"
            "^exit"
          ];
        };

        daemon = lib.mkIf daemonEnabled {
          enable = true;
          logLevel = null;
        };
      };

      zsh.initContent = lib.mkIf sync.enable (lib.mkAfter ''
        [[ -e ${lib.escapeShellArg enrolledMarker} ]] || print -u2 -- ${lib.escapeShellArg enrollWarning}
      '');
      nushell.extraConfig = lib.mkIf sync.enable (lib.mkAfter ''
        if not ("${enrolledMarker}" | path exists) { print -e "${enrollWarning}" }
      '');

      bash.shellAliases = threadAliases;
      zsh.shellAliases = threadAliases;
      nushell.shellAliases = threadAliases;
    };

    modules.ai.agents = {
      claude-code = {
        settings.hooks = lib.mkIf (has "claude-code") (bashHooks "claude-code" [
          "PreToolUse"
          "PostToolUse"
          "PostToolUseFailure"
        ]);
        mcpServers = lib.mkIf (hasMcp "claude-code") {
          atuin = {
            type = "stdio";
            command = atuin;
            args = ["mcp"];
          };
        };
      };
      codex = {
        hooks = lib.mkIf (has "codex") codexHooks;
        mcpServers = lib.mkIf (hasMcp "codex") {
          atuin = {
            command = atuin;
            args = ["mcp"];
          };
        };
      };
      pi = {
        extensions =
          lib.optionalAttrs (has "pi") {
            "atuin.ts" = harnessFile "pi" "pi/atuin.ts";
          }
          // lib.optionalAttrs (hasPicker "pi") {
            "atuin-history-picker.ts" = pickerFile "pi-history-picker" ./pi-history-picker.ts;
          };
        # Free ctrl+r from Pi's default app.session.rename binding to avoid a
        # startup extension shortcut conflict warning while keeping rename bound.
        keybindings."app.session.rename" = lib.mkIf (hasPicker "pi") (lib.mkDefault "alt+r");
        mcpServers = lib.mkIf (hasMcp "pi") {
          atuin = {
            command = atuin;
            args = ["mcp"];
          };
        };
      };
      opencode.plugins =
        lib.optionalAttrs (has "opencode") {
          "atuin.ts" = harnessFile "opencode" "opencode/atuin.v2.ts";
        }
        // lib.optionalAttrs (hasPicker "opencode") {
          "atuin-history/tui.ts" = pickerFile "opencode-history-picker" ./opencode-history-picker.ts;
        };
    };
  };
}
