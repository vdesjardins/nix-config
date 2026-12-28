{
  config,
  inputs,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.roles.ai.tools;
in {
  imports = [
    (lib.mkRenamedOptionModule
      ["roles" "ai" "tools" "sec-skills-audit" "enable"]
      ["roles" "ai" "tools" "skillspector" "enable"])
  ];

  options.roles.ai.tools = {
    enable = mkEnableOption "AI tools bundle (ollama, llamacpp, claude, opencode, herdr, parallel, mcp servers, skills)";

    # CLI Tools
    ollama = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Ollama";
      };
      settings = mkOption {
        type = lib.types.attrs;
        default = {
          enable = true;
          # WAITING(home-manager): set acceleration once the ollama module supports it
          # acceleration = "vulkan";
          package = pkgs.ollama-vulkan;
        };
        description = ''
          Configuration for the Ollama service, which provides a server for local large language models.
        '';
      };
    };

    llamacpp = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable llama.cpp";
      };
      settings = mkOption {
        type = lib.types.attrs;
        default = {
          enable = true;
          # Upstream keeps webui as a derivation attribute even when disabled,
          # which otherwise still adds it as a build dependency.
          package = (inputs.llamacpp.packages.${pkgs.stdenv.hostPlatform.system}.vulkan.override {useWebUi = false;}).overrideAttrs {
            webui = null;
          };
        };
        description = ''
          Configuration for the llamacpp service
        '';
      };
    };

    claude.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Claude CLI";
    };

    opencode = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable OpenCode CLI";
      };
      tailscale.enable = mkOption {
        type = types.bool;
        default = pkgs.stdenv.hostPlatform.isLinux;
        description = "Expose OpenCode through a named tailnet-only Tailscale Service on port 443";
      };
      daemon = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable OpenCode daemon service (systemd/launchd background service)";
        };
      };
    };

    openclaw = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable OpenClaw AI assistant";
      };
      gateway.enable = mkOption {
        type = types.bool;
        default = pkgs.stdenv.hostPlatform.isLinux;
        description = "Enable the OpenClaw gateway user service";
      };
      gateway.tailscale.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Expose OpenClaw through a named tailnet-only Tailscale Service on port 443";
      };
    };

    herdr.enable = mkOption {
      type = types.bool;
      default = !pkgs.stdenv.hostPlatform.isDarwin;
      description = "Enable Herdr";
    };

    herdr-app.enable = mkOption {
      type = types.bool;
      default = !pkgs.stdenv.hostPlatform.isDarwin;
      description = "Enable the Herdr desktop app";
    };

    officecli.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable OfficeCLI";
    };

    pi = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable pi coding agent";
      };

      radius.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Radius MCP for Pi only, authenticated via /login radius";
      };

      packages = mkOption {
        type = types.listOf types.package;
        default = with my-packages;
          [
            pi-fff
            pi-files-widget
            pi-tokyo-night-storm
            pi-markdown-preview
            pi-opentelemetry
          ]
          ++ lib.optional cfg.open-code-review.enable pi-open-code-review;
        description = "Pi packages built by Nix, referenced as local store paths";
      };

      keybindings = mkOption {
        type = types.attrsOf (types.either types.str (types.listOf types.str));
        default = {
          "app.tree.foldOrUp" = ["left" "ctrl+left" "alt+left"];
          "app.tree.unfoldOrDown" = ["right" "ctrl+right" "alt+right"];
          "tui.editor.cursorUp" = ["up" "ctrl+p"];
          "tui.editor.cursorDown" = ["down" "ctrl+n"];
          "app.model.cycleForward" = [];
          "app.model.select" = [];
        };
        description = "Custom keybindings for pi, written to ~/.pi/agent/keybindings.json";
      };

      settings = mkOption {
        type = types.attrsOf types.anything;
        default = {};
        description = "Additional keys merged into ~/.pi/agent/settings.json (Nix wins for defined keys)";
      };
    };

    zaly = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable zaly coding agent";
      };

      settings = mkOption {
        type = types.attrsOf types.anything;
        default = {};
        description = "Additional keys merged into ~/.config/zaly/config.json";
      };

      models = mkOption {
        type = types.attrsOf types.anything;
        default = {};
        description = "Provider and model overrides written to ~/.config/zaly/models.json";
      };
    };

    coding-agent-search.enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable coding-agent-search - code search tool for LLM agents (disabled: package removed from upstream)";
    };

    skillspector.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable NVIDIA SkillSpector - security scanner for AI agent skills";
    };

    ccusage.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable ccusage - analyze coding agent CLI token usage and costs";
    };

    tokscale.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable tokscale - track coding agent token usage and costs";
    };

    hex.enable = mkOption {
      type = types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = "Enable Hex local voice dictation";
    };

    sandbox-runtime.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable sandbox-runtime - AI agent execution environments";
    };

    openshell.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable OpenShell - safe, private runtime for autonomous AI agents";
    };

    graphify.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable graphify - Claude Code skill to turn code/docs into queryable knowledge graph";
    };

    beads.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Beads - Dolt-backed graph issue tracker for AI coding agents";
    };

    diagnose-crash.enable = mkOption {
      type = types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = "Enable diagnose-crash - on-demand coredumpctl crash diagnosis CLI backed by coding agents";
    };

    parallel = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Parallel CLI and agent skills";
      };
      skills.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Parallel Agent Skills";
      };
    };

    open-code-review = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Open Code Review CLI and agent skills";
      };
      skills.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Open Code Review agent skills";
      };
    };

    crit = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable crit local-first review tool for plans, diffs, and web pages";
      };
      skills.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable crit agent skills (crit, crit-cli, crit-story)";
      };
    };

    plugins = {
      enable = mkEnableOption "plugins (all)";
      hunk.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable hunk terminal diff viewer with AI review skill";
      };
    };

    # MCP Servers
    mcp = {
      enable = mkEnableOption "MCP servers (all)";
      browse.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Browse MCP for browser control; connecting a browser is a separate manual step";
      };
      context7.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Context7 MCP server";
      };
      fff.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable FFF MCP server";
      };
      fluxcd.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable FluxCD MCP server";
      };
      git.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Git MCP server";
      };
      grep-app.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable grep-app MCP server";
      };
      github.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable GitHub MCP server";
      };
      grafana = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable Grafana MCP server";
        };
        grafanaUrl = mkOption {
          type = types.str;
          default = "";
          description = "Grafana URL for MCP server";
        };
      };
      home-assistant = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Enable read-only Home Assistant MCP server";
        };
        url = mkOption {
          type = types.str;
          default = "";
          description = "Home Assistant URL for MCP server";
        };
      };
      kubernetes.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Kubernetes MCP server";
      };
      knowledge-base = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable read-only, folder-scoped knowledge base MCP server and skill";
        };
        vaultPath = mkOption {
          type = types.str;
          default = "${config.home.homeDirectory}/Documents/Obsidian/main";
          description = "Path to the local Markdown knowledge base vault";
        };
        allowedFolders = mkOption {
          type = types.listOf types.str;
          default = ["notes"];
          description = "Approved read-only vault-relative folders exposed to agents";
        };
        privateFolders = mkOption {
          type = types.listOf types.str;
          default = ["journal"];
          description = "Private vault-relative folders excluded from agent access and indexes";
        };
        allowDirectWrites = mkOption {
          type = types.bool;
          default = true;
          description = "Allow coding agents to directly write Markdown notes under allowedFolders";
        };
        skills.enable = mkOption {
          type = types.bool;
          default = true;
          description = "Install the knowledge-base agent skill";
        };
      };
      nixos.enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable NixOS MCP server (disabled by default due to fastmcp/mcp version mismatch)";
      };
      playwright.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Playwright MCP server";
      };
      rea = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable REA reverse-engineering CLI and MCP server, with Ghidra";
        };
        skills.enable = mkOption {
          type = types.bool;
          default = true;
          description = "Install the reverse-engineer-anything agent skill";
        };
      };
      sequential-thinking.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Sequential Thinking MCP server";
      };
      memory-service.enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable Memory Service MCP server";
      };
      mcporter.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable mcporter - MCP server CLI/runtime";
      };
      tmux-mcp.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable tmux-mcp MCP server";
      };
      exa.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable exa MCP server";
      };
    };

    # Commands
    commands = {
      enable = mkEnableOption "Commands (all)";
      common.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable common AI commands";
      };
    };

    # Instructions
    instructions = {
      enable = mkEnableOption "Instructions (all)";
      common.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable common AI instructions";
      };
      karpathy.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Karpathy AI coding guidelines";
      };
    };

    # Skills
    skills = {
      enable = mkEnableOption "Skills (all)";
      collections = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable curated portable engineering skills";
        };
        selections = {
          mattpocock = mkOption {
            type = types.listOf types.str;
            default = ["diagnosing-bugs" "codebase-design" "improve-codebase-architecture" "grill-with-docs" "prototype" "retro" "to-questionnaire" "handoff" "wayfinder" "wizard" "to-spec" "to-tickets" "implement-spec" "implement" "triage" "research" "ask-matt"];
            description = "Selected Matt Pocock skills; required companions are included automatically";
          };
          pstack = mkOption {
            type = types.listOf types.str;
            default = [
              "why"
              "benchmark-checklist"
              "how"
              "unslop"
              "bro"
              "ketchup"
              "ketchup-video"
              "teach"
              "technical-writing"
              "blast-radius"
              "tdd"
              "correct"
              "sharpen"
              "reframe"
              "in-your-own-words"
              "principle-attack-the-premise"
              "principle-boundary-discipline"
              "principle-build-the-lever"
              "principle-encode-lessons-in-structure"
              "principle-exhaust-the-design-space"
              "principle-experience-first"
              "principle-explain-the-number"
              "principle-fix-root-causes"
              "principle-foundational-thinking"
              "principle-guard-the-context-window"
              "principle-laziness-protocol"
              "principle-make-operations-idempotent"
              "principle-migrate-callers-then-delete-legacy-apis"
              "principle-minimize-reader-load"
              "principle-model-the-domain"
              "principle-never-block-on-the-human"
              "principle-outcome-oriented-execution"
              "principle-prove-it-works"
              "principle-redesign-from-first-principles"
              "principle-separate-before-serializing-shared-state"
              "principle-sequence-verifiable-units"
              "principle-subtract-before-you-add"
              "principle-test-behavior-not-implementation"
              "principle-type-system-discipline"
              "create-verification-skill"
              "maintain-verification-skill"
              "create-formal-verification-skill"
              "maintain-formal-verification-skill"
            ];
            description = "Selected pstack skills; required companions are included automatically";
          };
          addy = mkOption {
            type = types.listOf types.str;
            default = ["source-driven-development" "security-and-hardening"];
            description = "Selected Addy Osmani skills; required companions are included automatically";
          };
        };
      };
      dispatch.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable dispatch skill";
      };
      conventional-commits.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable conventional-commits skill";
      };
      skill-creator.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable skill-creator";
      };
      skill-reviewer.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable skill-reviewer";
      };
      writing-skills.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable writing-skills";
      };
      agent-browser.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable agent-browser skill";
      };
      timewarrior.enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable timewarrior skill";
      };
      tmux.enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable tmux skill";
      };
      flux.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable FluxCD skill";
      };
      land-it.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable land-it skill";
      };
      wrap-up.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable wrap-up skill";
      };
      ship-it.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable ship-it skill";
      };
      officecli.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable OfficeCLI skill bundle";
      };
      coding-agent-search.enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable coding-agent-search skill (disabled: package removed from upstream)";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages =
      lib.optionals cfg.llamacpp.enable [cfg.llamacpp.settings.package];

    modules = {
      services.ollama = mkIf cfg.ollama.enable cfg.ollama.settings;

      shell.tools = {
        claude.enable = cfg.claude.enable;
      };

      ai = {
        agents = {
          opencode = {
            inherit (cfg.opencode) enable;
            daemon.enable = cfg.opencode.daemon.enable;
            web.tailscale.enable = cfg.opencode.tailscale.enable;
          };
          openclaw = {
            inherit (cfg.openclaw) enable;
            gateway = {
              inherit (cfg.openclaw.gateway) enable;
              tailscale.enable = cfg.openclaw.gateway.tailscale.enable;
            };
          };
          herdr.enable = cfg.herdr.enable;
          herdr-app.enable = cfg.herdr-app.enable;
          pi = {
            inherit (cfg.pi) enable packages keybindings settings;
            radius.enable = cfg.pi.radius.enable;
          };
          zaly = {
            inherit (cfg.zaly) enable settings models;
          };
        };

        plugins = {
          hunk.enable = cfg.plugins.hunk.enable;
        };

        tools = {
          coding-agent-search.enable = cfg.coding-agent-search.enable;
          skillspector.enable = cfg.skillspector.enable;
          hex = {
            enable = cfg.hex.enable;
            autostart = true;
          };
          ccusage.enable = cfg.ccusage.enable;
          tokscale.enable = cfg.tokscale.enable;
          sandbox-runtime.enable = cfg.sandbox-runtime.enable;
          openshell.enable = cfg.openshell.enable;
          graphify.enable = cfg.graphify.enable;
          beads.enable = cfg.beads.enable;
          diagnose-crash.enable = cfg.diagnose-crash.enable;
          officecli = {
            enable = cfg.officecli.enable;
            skills.enable = cfg.skills.officecli.enable;
          };
          parallel = {
            enable = cfg.parallel.enable;
            skills.enable = cfg.parallel.skills.enable;
          };
          open-code-review = {
            enable = cfg.open-code-review.enable;
            skills.enable = cfg.open-code-review.skills.enable;
          };
          crit = {
            enable = cfg.crit.enable;
            skills.enable = cfg.crit.skills.enable;
          };
        };

        mcp = {
          browse.enable = cfg.mcp.browse.enable;
          context7.enable = cfg.mcp.context7.enable;
          fff.enable = cfg.mcp.fff.enable;
          fluxcd.enable = cfg.mcp.fluxcd.enable;
          git.enable = cfg.mcp.git.enable;
          grep-app.enable = cfg.mcp.grep-app.enable;
          github.enable = cfg.mcp.github.enable;
          grafana = {
            inherit (cfg.mcp.grafana) enable grafanaUrl;
          };
          home-assistant = {
            inherit (cfg.mcp.home-assistant) enable url;
          };
          kubernetes.enable = cfg.mcp.kubernetes.enable;
          knowledge-base = {
            inherit (cfg.mcp.knowledge-base) enable vaultPath allowedFolders privateFolders allowDirectWrites;
            skills.enable = cfg.mcp.knowledge-base.skills.enable;
          };
          nixos.enable = cfg.mcp.nixos.enable;
          playwright.enable = cfg.mcp.playwright.enable;
          rea = {
            inherit (cfg.mcp.rea) enable;
            skills.enable = cfg.mcp.rea.skills.enable;
          };
          sequential-thinking.enable = cfg.mcp.sequential-thinking.enable;
          memory-service.enable = cfg.mcp.memory-service.enable;
          mcporter.enable = cfg.mcp.mcporter.enable;
          tmux-mcp.enable = cfg.mcp.tmux-mcp.enable;
          exa.enable = cfg.mcp.exa.enable;
        };

        commands = {
          common.enable = cfg.commands.common.enable;
        };

        instructions = {
          common.enable = cfg.instructions.common.enable;
          karpathy.enable = cfg.instructions.karpathy.enable;
        };

        skills = {
          collections = {
            inherit (cfg.skills.collections) enable selections;
          };
          dispatch.enable = cfg.skills.dispatch.enable;
          conventional-commits.enable = cfg.skills.conventional-commits.enable;
          skill-creator.enable = cfg.skills.skill-creator.enable;
          skill-reviewer.enable = cfg.skills.skill-reviewer.enable;
          writing-skills.enable = cfg.skills.writing-skills.enable;
          agent-browser.enable = cfg.skills.agent-browser.enable;
          timewarrior.enable = cfg.skills.timewarrior.enable;
          tmux.enable = cfg.skills.tmux.enable;
          flux.enable = cfg.skills.flux.enable;
          land-it.enable = cfg.skills.land-it.enable;
          wrap-up.enable = cfg.skills.wrap-up.enable;
          ship-it.enable = cfg.skills.ship-it.enable;
          coding-agent-search.enable = cfg.skills.coding-agent-search.enable;
        };
      };
    };
  };
}
