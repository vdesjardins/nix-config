{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.rex;
  inherit (cfg.agents) sessionNaming;
  has = agent: builtins.elem agent cfg.agents.hooks;

  # The stub only points at `rex __internal skill`, so it is taken from the
  # pinned package rather than copied into this repository.
  skill = pkgs.runCommand "rex-skill" {} ''
    export HOME="$TMPDIR/home" CLAUDE_CONFIG_DIR="$TMPDIR/claude"
    ${lib.getExe cfg.package} skill setup --autostart=false --agent claude --session-naming=${lib.boolToString sessionNaming}
    cp -r "$CLAUDE_CONFIG_DIR/skills/rex" "$out"
  '';

  # `rex skill status` recognizes its hooks by these exact commands, so they
  # call `rex` from PATH instead of a store path.
  handler = event: agent: flags: {
    type = "command";
    command = "/bin/sh -c 'rex __internal ${event} --agent ${agent}${flags} 2>/dev/null || true'";
    timeout = 5;
  };
  sessionStart = agent: handler "session-start" agent (lib.optionalString (!sessionNaming) " --feature-session-naming=false");
  promptSubmit = agent: handler "prompt-submit" agent "";
in {
  options.modules.shell.tools.rex.agents = {
    skill.enable = lib.mkEnableOption "the Rex skill for AI coding agents" // {default = true;};

    hooks = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["claude-code" "codex" "antigravity"]);
      default = ["claude-code" "codex" "antigravity"];
      description = ''
        AI coding agents told their Rex context by hooks. Together with the
        skill, this replaces `rex skill setup`. OpenCode and Pi have no hook
        support in Rex.
      '';
    };

    sessionNaming = lib.mkEnableOption "agents naming the Rex session after their task";
  };

  config = lib.mkIf cfg.enable {
    modules.ai = {
      registry.skills = lib.mkIf cfg.agents.skill.enable {rex.source = skill;};

      agents = {
        claude-code.settings = lib.mkIf (has "claude-code") {
          hooks = {
            SessionStart = [{hooks = [(sessionStart "claude")];}];
            UserPromptSubmit = [{hooks = [(promptSubmit "claude")];}];
          };
        };

        codex.hooks = lib.mkIf (has "codex") {
          SessionStart = [{hooks = [(sessionStart "codex" // {statusMessage = "Loading Rex terminal context";})];}];
          UserPromptSubmit = [{hooks = [(promptSubmit "codex" // {statusMessage = "Checking which Rex app is in use";})];}];
        };

        antigravity.globalHooks = lib.mkIf (has "antigravity") {
          rex.SessionStart = [(sessionStart "agy")];
        };
      };
    };
  };
}
