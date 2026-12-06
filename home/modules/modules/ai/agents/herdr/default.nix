{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) anything attrsOf bool package;

  defaultSettings = {
    onboarding = false;
    theme = {
      name = "tokyo-night";
    };
    terminal = {
      shell_mode = "auto";
      new_cwd = "follow";
    };
    update = {
      channel = "stable";
      version_check = true;
      manifest_check = true;
    };
    keys = {
      prefix = "ctrl+space";
      reload_config = "prefix+r";
      detach = "prefix+d";
      new_workspace = "prefix+u";
      # Back-and-forth focus history, rather than workspace list order.
      last_pane = "prefix+b";
      workspace_picker = "prefix+w";
      toggle_sidebar = "prefix+t";
      goto = "prefix+shift+s";
      new_tab = "prefix+c";
      rename_tab = "prefix+comma";
      previous_tab = "prefix+p";
      next_tab = "prefix+n";
      switch_tab = "prefix+1..9";
      close_tab = "prefix+ampersand";
      rename_pane = "prefix+shift+p";
      edit_scrollback = "prefix+e";
      focus_pane_left = [
        "prefix+h"
        "ctrl+h"
      ];
      focus_pane_down = [
        "prefix+j"
        "ctrl+j"
      ];
      focus_pane_up = [
        "prefix+k"
        "ctrl+k"
      ];
      focus_pane_right = [
        "prefix+l"
        "ctrl+l"
      ];
      cycle_pane_next = "prefix+ctrl+a";
      cycle_pane_previous = "prefix+shift+ctrl+a";
      split_vertical = "prefix+v";
      split_horizontal = "prefix+s";
      resize_mode = "prefix+Z";
    };
    ui = {
      toast = {
        delivery = "off";
        delay_seconds = 1;
      };
      sound = {
        agents = {
          droid = "off";
        };
      };
    };
    experimental = {
      pane_history = false;
    };
  };

  tomlFormat = pkgs.formats.toml {};

  cfg = config.modules.ai.agents.herdr;
  agents = config.modules.ai.agents;

  herdrSkill = pkgs.runCommand "herdr-skill" {} ''
    mkdir -p "$out"
    ${lib.getExe cfg.package} --skill > "$out/SKILL.md"
    test -s "$out/SKILL.md"
  '';

  skillTargets = lib.filter (target: target.enable) [
    {
      enable = agents.pi.enable;
      path = ".pi/agent/skills/herdr";
    }
    {
      enable = agents.kiro.enable;
      path = ".kiro/skills/herdr";
    }
    {
      enable = agents.github-copilot-cli.enable;
      path = ".copilot/skills/herdr";
    }
    {
      enable = agents.claude-code.enable;
      path = ".claude/skills/herdr";
    }
    {
      enable = agents.codex.enable;
      path = ".agents/skills/herdr";
    }
    {
      enable = agents.antigravity.enable;
      path = ".gemini/antigravity-cli/skills/herdr";
    }
  ];
in {
  options.modules.ai.agents.herdr = {
    enable = mkEnableOption "herdr";

    package = mkOption {
      type = package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr;
      description = "herdr terminal workspace manager package";
    };

    installSkill = mkOption {
      type = bool;
      default = true;
      description = "Install the built-in Herdr skill generated from `herdr --skill` for enabled coding agents";
    };

    settings = mkOption {
      type = attrsOf anything;
      default = defaultSettings;
      description = "Herdr config written to ~/.config/herdr/config.toml";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    home.file = mkIf cfg.installSkill (
      lib.listToAttrs (map (target:
        lib.nameValuePair target.path {
          source = herdrSkill;
        })
      skillTargets)
    );

    xdg.configFile =
      {
        "herdr/config.toml".source = tomlFormat.generate "herdr-config.toml" cfg.settings;
      }
      // lib.optionalAttrs (cfg.installSkill && agents.opencode.enable) {
        "opencode/skills/herdr".source = herdrSkill;
      };

    modules.ai.agents = mkIf cfg.installSkill {
      kiro.settings.resources = mkIf agents.kiro.enable [
        "skill://${config.home.homeDirectory}/.kiro/skills/herdr"
      ];
      github-copilot-cli.settings.resources = mkIf agents.github-copilot-cli.enable [
        "skill://${config.home.homeDirectory}/.copilot/skills/herdr"
      ];
    };
  };
}
