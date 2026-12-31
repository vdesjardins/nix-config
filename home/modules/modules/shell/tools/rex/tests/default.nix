{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  # Installed defaults and script checks stay on the real hosts; option,
  # service and disable variants run on focused fixtures so each variant does
  # not re-evaluate a full home.
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  mac = flake.homeConfigurations."vince@dev-mac";
  macAgent = mac.config.launchd.agents.rex;

  root = ../../../..;
  rexModules = [
    (root + "/ai/registry")
    (root + "/ai/agents/antigravity")
    (root + "/ai/agents/claude-code")
    (root + "/ai/agents/codex")
    (root + "/ai/tools/diagnose-crash")
    (root + "/shell/nushell")
    (root + "/shell/tools/rex")
  ];
  fixture = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inherit (flake) inputs;
      my-packages = flake.packages.${system};
    };
    modules =
      rexModules
      ++ [
        {
          home = {
            username = "rex-test";
            homeDirectory = "/home/rex-test";
            stateVersion = "24.11";
            sessionVariables = {
              EDITOR = "nvim";
              VISUAL = "nvim";
            };
          };
          modules = {
            ai.agents = {
              antigravity.enable = true;
              claude-code.enable = true;
              codex.enable = true;
            };
            shell.tools.rex.enable = true;
          };
        }
      ];
  };
  fixtureCfg = fixture.config;
  extend = settings: (fixture.extendModules {modules = [settings];}).config;

  macFixture = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit (mac) pkgs;
    extraSpecialArgs = {
      inherit (flake) inputs;
      my-packages = flake.packages.aarch64-darwin;
    };
    modules =
      rexModules
      ++ [
        {
          home = {
            username = "rex-test";
            homeDirectory = "/Users/rex-test";
            stateVersion = "24.11";
          };
          modules.shell.tools.rex.enable = true;
        }
      ];
  };
  macExtend = settings: (macFixture.extendModules {modules = [settings];}).config;
  macWithout = settings: (macExtend settings).launchd.agents;
  macWithoutTailscale = macExtend {
    modules.shell.tools.rex.server.tailscale = {
      enable = lib.mkForce false;
      allowTailnetMembers = lib.mkForce false;
      advertiseTags = lib.mkForce [];
    };
  };
  macWithAllTailscaleOpts = macExtend {
    modules.shell.tools.rex.server.tailscale = {
      enable = lib.mkForce true;
      hostname = lib.mkForce "rex-test";
      controlUrl = lib.mkForce "https://headscale.example.com";
      allowTailnetMembers = lib.mkForce true;
      authKeyFile = lib.mkForce "/run/secrets/rex-ts-key";
      advertiseTags = lib.mkForce ["tag:rex" "tag:dev"];
    };
  };
  macWithInvalidTags = macExtend {
    modules.shell.tools.rex.server.tailscale = {
      enable = lib.mkForce true;
      allowTailnetMembers = lib.mkForce false;
      advertiseTags = lib.mkForce ["tag:rex"];
    };
  };
  withoutRex = extend {modules.shell.tools.rex.enable = lib.mkForce false;};
  withoutCloser = extend {modules.shell.tools.rex.closeEmptySessions.enable = lib.mkForce false;};
  withoutServer = extend {modules.shell.tools.rex.server.enable = lib.mkForce false;};
  closerOf = config: config.systemd.user.services.rex-close-empty-sessions or null;
  withoutBeadLabels = extend {modules.shell.tools.rex.beadLabels.enable = lib.mkForce false;};
  withoutQuickSelect = extend {modules.shell.tools.rex.quickSelect.enable = lib.mkForce false;};
  withoutPaneEdgeMove = extend {modules.shell.tools.rex.paneEdgeMove.enable = lib.mkForce false;};
  paneEdgeMoveBound = c:
    builtins.match ".*dofile\\(\"[^\"]*-pane-move\\.lua\"\\).*" c.modules.shell.tools.rex.extraConfig != null;
  quickSelectBound = c:
    builtins.match ".*dofile\\(\"[^\"]*-quick-select\\.lua\"\\).*" c.modules.shell.tools.rex.extraConfig != null;
  # The check reads the script's path out of this file as it builds: moving the
  # config's string context onto the path breaks under Determinate's lazy trees.
  rexExtraConfig = pkgs.writeText "rex-extra-config.lua" cfg.modules.shell.tools.rex.extraConfig;
  quickSelectPatterns = pkgs.writeText "quick-select-patterns.json" (builtins.toJSON cfg.modules.shell.tools.rex.quickSelect.patterns);
  completionsOf = config: lib.filter (p: lib.getName p == "rex-completions") config.home.packages;
  completions = lib.head (completionsOf cfg);
  nushellSource = lib.findFirst (lib.hasSuffix "-completion.nu") null (lib.splitString "\n" cfg.programs.nushell.extraConfig);
  withoutAgents = extend {
    modules.shell.tools.rex.agents = {
      skill.enable = lib.mkForce false;
      hooks = lib.mkForce [];
    };
  };
  withNaming = extend {modules.shell.tools.rex.agents.sessionNaming = lib.mkForce true;};
  withoutCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
  withCustomEditor = extend {home.sessionVariables.EDITOR = lib.mkForce "hx";};
  withExplicitRexEditor = extend {services.rex.environment.EDITOR = "vi";};

  skillOf = c: c.modules.ai.registry.skills.rex.source;
  rexCommands = groups: builtins.filter (lib.hasInfix "rex __internal") (map (h: h.command) (lib.concatMap (g: g.hooks) groups));
  claudeHooks = c: event: rexCommands (c.programs.claude-code.settings.hooks.${event} or []);
  codexHooks = c: event: rexCommands (c.modules.ai.agents.codex.hooks.${event} or []);
  agyHooks = c: c.modules.ai.agents.antigravity.globalHooks;
  noHooks = c:
    lib.all (event: claudeHooks c event == [] && codexHooks c event == []) ["SessionStart" "UserPromptSubmit"]
    && agyHooks c == {};

  # What activation and Home Manager would write, compared with what
  # `rex skill status` of the pinned package expects.
  hooksJson = hooks: pkgs.writeText "hooks.json" (builtins.toJSON {inherit hooks;});
  status = name: c:
    pkgs.runCommand "rex-skill-status-${name}" {nativeBuildInputs = [pkgs.jq];} ''
      export HOME="$PWD/home" CLAUDE_CONFIG_DIR="$PWD/home/.claude" CODEX_HOME="$PWD/home/.codex"
      mkdir -p "$HOME/.claude/skills" "$HOME/.codex" "$HOME/.agents/skills" "$HOME/.gemini/config"
      cp -r ${skillOf c} "$HOME/.claude/skills/rex"
      cp -r ${skillOf c} "$HOME/.agents/skills/rex"
      cp ${hooksJson c.programs.claude-code.settings.hooks} "$HOME/.claude/settings.json"
      cp ${c.home.file.".codex/hooks.json".source} "$HOME/.codex/hooks.json"
      cp ${pkgs.writeText "agy-hooks.json" (builtins.toJSON (agyHooks c))} "$HOME/.gemini/config/hooks.json"
      ${lib.getExe c.programs.rex.package} skill status --autostart=false --json >status.json
      ${lib.getExe c.programs.rex.package} skill status --autostart=false | tee status.txt
      if grep -Eq 'missing|outdated|conflict' status.txt; then
        cat status.json
        exit 1
      fi
      test "$(grep -c current status.txt)" = 10
      touch "$out"
    '';
in {
  systems = ["x86_64-linux"];
  assertions = {
    darwinRexTailscaleConfigured =
      macAgent.enable
      && macAgent.config.KeepAlive
      && lib.drop 1 macAgent.config.ProgramArguments
      == [
        "server"
        "run"
        "--socket-mode"
        "0600"
        "--tailscale"
        "--tailscale-hostname"
        "rex-dev-mac"
        "--tailscale-allow-tailnet-members"
        "--tailscale-advertise-tag"
        "tag:rex-dev-mac"
      ];
    darwinRexTailscaleCanBeDisabled =
      lib.drop 1 macWithoutTailscale.launchd.agents.rex.config.ProgramArguments
      == ["server" "run" "--socket-mode" "0600"];
    darwinRexTailscaleAllOptions =
      lib.drop 1 macWithAllTailscaleOpts.launchd.agents.rex.config.ProgramArguments
      == [
        "server"
        "run"
        "--socket-mode"
        "0600"
        "--tailscale"
        "--tailscale-hostname"
        "rex-test"
        "--tailscale-control-url"
        "https://headscale.example.com"
        "--tailscale-allow-tailnet-members"
        "--tailscale-auth-key-file"
        "/run/secrets/rex-ts-key"
        "--tailscale-advertise-tag"
        "tag:rex"
        "--tailscale-advertise-tag"
        "tag:dev"
      ];
    darwinRexTailscaleTagsRequireAllowTailnetMembers =
      !(builtins.tryEval (builtins.length macWithInvalidTags.assertions)).success;
    darwinRexServerCanBeDisabled =
      !(macWithout {modules.shell.tools.rex.server.enable = lib.mkForce false;} ? rex)
      && !(macWithout {modules.shell.tools.rex.enable = lib.mkForce false;} ? rex);
    rexCompletionsInstalled = lib.length (completionsOf cfg) == 1;
    rexNushellCompletionSourced = nushellSource != null;
    disablingRexRemovesCompletions =
      completionsOf withoutRex
      == []
      && !(lib.any (lib.hasSuffix "-completion.nu") (lib.splitString "\n" withoutRex.programs.nushell.extraConfig));
    rexEmptySessionCloserConfigured = closerOf cfg != null && lib.elem "rex.service" (closerOf cfg).Install.WantedBy;
    # sd-switch ignores `<service>.wants`, so a switch would leave these dead.
    rexServicesStartOnSwitch = lib.all (name: cfg.xdg.configFile ? "systemd/user/default.target.wants/${name}.service") (
      lib.filter (lib.hasPrefix "rex-") (lib.attrNames cfg.systemd.user.services)
    );
    disablingCloserKeepsServer =
      closerOf withoutCloser == null && withoutCloser.systemd.user.services ? rex;
    disablingRexOrServerRemovesCloser =
      closerOf withoutRex == null && closerOf withoutServer == null;
    paneEdgeMoveConfigured = paneEdgeMoveBound cfg;
    disablingPaneEdgeMoveKeepsQuickSelect =
      !(paneEdgeMoveBound withoutPaneEdgeMove) && quickSelectBound withoutPaneEdgeMove;
    disablingQuickSelectKeepsPaneEdgeMove = paneEdgeMoveBound withoutQuickSelect;
    quickSelectConfigured = quickSelectBound cfg;
    disablingQuickSelectRemovesOnlyItsBinding =
      !(quickSelectBound withoutQuickSelect) && withoutQuickSelect.programs.rex.enable;
    disablingRexRemovesQuickSelect = !(withoutRex.xdg.configFile ? "rex/init.lua");
    rexEnabled = cfg.programs.rex.enable && cfg.services.rex.enable;
    rexUserServiceConfigured = cfg.systemd.user.services ? rex;
    rexServiceForwardsEditorEnv =
      cfg.services.rex.environment.EDITOR
      == cfg.home.sessionVariables.EDITOR
      && cfg.services.rex.environment.VISUAL == cfg.home.sessionVariables.VISUAL
      && lib.elem "\"EDITOR=${cfg.home.sessionVariables.EDITOR}\"" cfg.systemd.user.services.rex.Service.Environment
      && lib.elem "\"VISUAL=${cfg.home.sessionVariables.VISUAL}\"" cfg.systemd.user.services.rex.Service.Environment;
    rexServiceTracksSessionEditorOverride =
      withCustomEditor.services.rex.environment.EDITOR
      == "hx"
      && lib.elem "\"EDITOR=hx\"" withCustomEditor.systemd.user.services.rex.Service.Environment;
    rexServiceAllowsExplicitEditorOverride =
      withExplicitRexEditor.services.rex.environment.EDITOR
      == "vi"
      && lib.elem "\"EDITOR=vi\"" withExplicitRexEditor.systemd.user.services.rex.Service.Environment;
    rexBeadLabelsServiceConfigured = cfg.systemd.user.services ? rex-bead-labels;
    disablingRexBeadLabelsRemovesService =
      withoutBeadLabels.systemd.user.services ? rex
      && !(withoutBeadLabels.systemd.user.services ? rex-bead-labels);
    rexReloadActivationPresent = cfg.home.activation ? rexReloadConfig;
    rexReloadActivationOrdered = let
      entry = cfg.home.activation.rexReloadConfig;
    in
      lib.all (dep: lib.elem dep entry.after) ["writeBoundary" "rexRuntimeConfig" "reloadSystemd"]
      && lib.hasInfix "reload-config.sh" (builtins.unsafeDiscardStringContext entry.data)
      && lib.hasInfix "REX_CONFIG=" (builtins.unsafeDiscardStringContext entry.data);
    disablingRexRemovesReloadActivation = !(withoutRex.home.activation ? rexReloadConfig);
    disablingServerKeepsReloadActivation = withoutServer.home.activation ? rexReloadConfig;
    rexConfigManaged = cfg.xdg.configFile ? "rex/init.lua";
    rexUsesLocalSocketOnly = cfg.services.rex.extraListen == [] && !cfg.services.rex.allowAnonymous;
    rexTailscaleConfigured =
      cfg.services.rex.tailscale.enable
      && cfg.services.rex.tailscale.hostname == "rex-v"
      && cfg.services.rex.tailscale.allowTailnetMembers
      && cfg.services.rex.tailscale.advertiseTags == ["tag:rex-v"]
      && cfg.services.rex.tailscale.authKeyFile == null;
    disablingRexRemovesProgramAndService =
      !withoutRex.programs.rex.enable
      && !withoutRex.services.rex.enable
      && !withoutRex.services.rex.tailscale.enable
      && !(withoutRex.systemd.user.services ? rex)
      && !(withoutRex.systemd.user.services ? rex-bead-labels)
      && !(withoutRex.xdg.configFile ? "rex/init.lua");
    rexSkillRegistered = cfg.modules.ai.registry.skills ? rex;
    rexSkillInstalledForAgents = cfg.home.file ? ".claude/skills/rex" && cfg.home.file ? ".agents/skills/rex";
    rexClaudeHooksOnce = lib.all (event: lib.length (claudeHooks cfg event) == 1) ["SessionStart" "UserPromptSubmit"];
    rexCodexHooksOnce = lib.all (event: lib.length (codexHooks cfg event) == 1) ["SessionStart" "UserPromptSubmit"];
    rexAntigravityHook = agyHooks cfg ? rex;
    sessionNamingDefaultsOff = lib.all (lib.hasInfix "--feature-session-naming=false") (claudeHooks cfg "SessionStart" ++ codexHooks cfg "SessionStart");
    sessionNamingOptIn = !lib.any (lib.hasInfix "--feature-session-naming") (claudeHooks withNaming "SessionStart" ++ codexHooks withNaming "SessionStart");
    disablingRexRemovesAgentIntegration =
      noHooks withoutRex
      && !(withoutRex.modules.ai.registry.skills ? rex)
      && !(withoutRex.home.file ? ".claude/skills/rex");
    agentIntegrationCanBeTurnedOff = noHooks withoutAgents && !(withoutAgents.modules.ai.registry.skills ? rex);
    # Claude's settings.json is merged, so the emptied lists must stay declared.
    claudeHookListsStayManaged = withoutRex.programs.claude-code.settings.hooks.UserPromptSubmit == [];
    rexDoesNotDependOnCodex = claudeHooks withoutCodex "SessionStart" == claudeHooks fixtureCfg "SessionStart";
  };
  checks = {
    rexSkillStatus = status "default" cfg;
    rexSkillStatusWithSessionNaming = status "session-naming" withNaming;
    rexCompletions =
      pkgs.runCommand "rex-completions-check" {
        nativeBuildInputs = [cfg.programs.rex.package pkgs.bashInteractive pkgs.nushell pkgs.zsh];
      } ''
        export HOME="$TMPDIR"
        bash ${./completion.bash} ${pkgs.bash-completion} ${completions}
        zsh -fc 'fpath=(${completions}/share/zsh/site-functions $fpath); autoload -Uz compinit; compinit -u -D; [[ $_comps[rex] == _rex ]] && autoload +X _rex'
        test -s ${completions}/share/fish/vendor_completions.d/rex.fish
        nu --no-config-file ${pkgs.writeText "rex-completion-test.nu" ''
          $env.config.completions.external.completer = {|spans| ["previous"] }
          ${nushellSource}
          source ${./completion-test.nu}
        ''}
        touch "$out"
      '';
    rexBinaryAndConfig = pkgs.runCommand "rex-binary-and-config-check" {} ''
      ${lib.getExe cfg.programs.rex.package} version >/dev/null
      REX_CONFIG=${cfg.xdg.configFile."rex/init.lua".source} ${lib.getExe cfg.programs.rex.package} config check >/dev/null
      grep -q 'rex.bind("ctrl+space>b", "client.focus_history.reverse", { scope = "session" })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+space>shift+b", "client.focus_history.reverse", { scope = "tab" })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+space>\[", "pane.copy_mode")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("shift+pageup", "client.scroll.page_up")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("shift+pagedown", "client.scroll.page_down")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+space>z", "pane.zoom")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+space>v", "pane.split", { direction = "right" })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+h", "pane.resize", { direction = "left", amount = 1 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+j", "pane.resize", { direction = "down", amount = 1 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+k", "pane.resize", { direction = "up", amount = 1 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+l", "pane.resize", { direction = "right", amount = 1 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+shift+h", "pane.resize", { direction = "left", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+shift+j", "pane.resize", { direction = "down", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+shift+k", "pane.resize", { direction = "up", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("alt+shift+l", "pane.resize", { direction = "right", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+alt+h", "pane.move.left")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+alt+j", "pane.move.down")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+alt+k", "pane.move.up")' ${cfg.xdg.configFile."rex/init.lua".source}
      grep -q 'rex.bind("ctrl+alt+l", "pane.move.right")' ${cfg.xdg.configFile."rex/init.lua".source}
      touch "$out"
    '';
    rexCloseEmptySessions =
      pkgs.runCommand "rex-close-empty-sessions-check" {
        nativeBuildInputs = [cfg.programs.rex.package pkgs.bashInteractive pkgs.jq];
      } ''
        export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
        mkdir -p -m 700 "$HOME" "$XDG_RUNTIME_DIR"
        bash ${./close-empty-sessions.sh} ${lib.escapeShellArg (closerOf cfg).Service.ExecStart}
        touch "$out"
      '';
    rexReloadConfig =
      pkgs.runCommand "rex-reload-config-check" {nativeBuildInputs = [pkgs.bashInteractive pkgs.coreutils];} ''
        bash ${./reload-config.sh} ${../reload-config.sh}
        touch "$out"
      '';
    rexQuickSelectPicker = pkgs.runCommand "rex-quick-select-picker-check" {nativeBuildInputs = [pkgs.python3];} ''
      PYTHONDONTWRITEBYTECODE=1 python3 ${./quick_select_test.py} ${../quick_select.py} ${quickSelectPatterns}
      touch "$out"
    '';
    rexQuickSelectAction =
      pkgs.runCommand "rex-quick-select-action-check" {
        nativeBuildInputs = [cfg.programs.rex.package pkgs.bashInteractive pkgs.jq];
      } ''
        export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
        mkdir -p -m 700 "$HOME" "$XDG_RUNTIME_DIR"
        lua=$(sed -n 's/.*dofile("\([^"]*-quick-select\.lua\)").*/\1/p' ${rexExtraConfig})
        bash ${./quick-select.sh} "$lua"
        touch "$out"
      '';
    rexPaneMove =
      pkgs.runCommand "rex-pane-move-check" {
        nativeBuildInputs = [cfg.programs.rex.package pkgs.bashInteractive pkgs.jq];
      } ''
        export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
        mkdir -p -m 700 "$HOME" "$XDG_RUNTIME_DIR"
        lua=$(sed -n 's/.*dofile("\([^"]*-pane-move\.lua\)").*/\1/p' ${rexExtraConfig})
        grep -q 'key = "\["' "$lua"
        grep -q 'key = "\]"' "$lua"
        grep -q 'rex.bind("ctrl+alt+" .. move.key, name)' "$lua"
        bash ${./pane-move.sh} "$lua"
        touch "$out"
      '';
    rexBeadLabels =
      pkgs.runCommand "rex-bead-labels-check" {
        nativeBuildInputs = [pkgs.lua5_1];
      } ''
        lua ${./bead-session-labels-test.lua} ${../bead-session-labels.lua}
        touch "$out"
      '';
  };
}
