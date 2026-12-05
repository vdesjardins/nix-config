{
  config,
  inputs,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkPackageOption;

  cfg = config.modules.ai.skills.agent-browser;
  upstream = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.agent-browser;
  firefoxDefault = pkgs.symlinkJoin {
    name = "agent-browser-${upstream.version}-firefox";
    paths = [upstream];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      # Bypass upstream Linux's wrapper, which forces the Chromium executable
      # even when selecting Firefox. Keep both defaults overridable.
      rm "$out/bin/agent-browser"
      makeWrapper ${upstream}/bin/${
        if pkgs.stdenv.hostPlatform.isLinux
        then ".agent-browser-wrapped"
        else "agent-browser"
      } "$out/bin/agent-browser" \
        --set-default AGENT_BROWSER_ENGINE firefox \
        ${lib.optionalString pkgs.stdenv.hostPlatform.isLinux "--set-default AGENT_BROWSER_EXECUTABLE_PATH ${lib.getExe pkgs.firefox}"}
    '';
  };
in {
  options.modules.ai.skills.agent-browser = {
    enable = mkEnableOption "agent-browser skill";
    package = mkPackageOption my-packages "skill-agent-browser" {};
  };

  config = mkIf cfg.enable {
    modules.ai.agents = {
      kiro.settings.resources = [
        "skill://${config.home.homeDirectory}/.kiro/skills/agent-browser"
      ];

      github-copilot-cli.settings.resources = [
        "skill://${config.home.homeDirectory}/.copilot/skills/agent-browser"
      ];
    };

    home.packages = [firefoxDefault];

    home.file = {
      ".kiro/skills/agent-browser".source = "${cfg.package}/skills/agent-browser";
      ".copilot/skills/agent-browser".source = "${cfg.package}/skills/agent-browser";
      ".pi/agent/skills/agent-browser".source = "${cfg.package}/skills/agent-browser";
      ".gemini/antigravity-cli/skills/agent-browser" = lib.mkIf config.modules.ai.agents.antigravity.enable {
        source = "${cfg.package}/skills/agent-browser";
      };
      ".agents/skills/agent-browser" = lib.mkIf config.modules.ai.agents.codex.enable {
        source = "${cfg.package}/skills/agent-browser";
      };
      ".claude/skills/agent-browser" = lib.mkIf config.modules.ai.agents.claude-code.enable {
        source = "${cfg.package}/skills/agent-browser";
      };
    };

    xdg.configFile = {
      "opencode/skill/agent-browser".source = "${cfg.package}/skills/agent-browser";
    };
  };
}
