{
  config,
  inputs,
  lib,
  my-packages,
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
      swap_pane_left = "ctrl+alt+h";
      swap_pane_down = "ctrl+alt+j";
      swap_pane_up = "ctrl+alt+k";
      swap_pane_right = "ctrl+alt+l";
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
  quickSelect = import ../../../../../../lib/quick-select.nix {inherit lib;};

  quickSelectPlugin = "hotchpotch.herdr-tiny-fingers";
  quickSelectRoot = "${cfg.quickSelect.package}/share/herdr/plugins/herdr-tiny-fingers";
  herdrEnv = "XDG_CONFIG_HOME=${lib.escapeShellArg config.xdg.configHome} ${lib.getExe cfg.package}";

  herdrSkill = pkgs.runCommand "herdr-skill" {} ''
    mkdir -p "$out"
    ${lib.getExe cfg.package} --skill > "$out/SKILL.md"
    test -s "$out/SKILL.md"
  '';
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

    commands = mkOption {
      type = lib.types.listOf (attrsOf lib.types.str);
      default = [];
      description = "Additional custom command keybindings.";
    };

    quickSelect = {
      enable = mkOption {
        type = bool;
        default = true;
        description = "Link herdr-tiny-fingers and bind prefix+f to copy on-screen matches by hint";
      };

      package = mkOption {
        type = package;
        default = my-packages.herdr-tiny-fingers;
        description = "herdr-tiny-fingers plugin package";
      };

      patterns = mkOption {
        type = lib.types.listOf quickSelect.quickSelectPatternType;
        default = quickSelect.quickSelectPatterns;
        description = "Regular expressions whose matches get a hint";
      };
    };

    settings = mkOption {
      type = attrsOf anything;
      default = defaultSettings;
      description = "Herdr config written to ~/.config/herdr/config.toml";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    modules.ai.agents.herdr.commands = mkIf cfg.quickSelect.enable [
      {
        key = "prefix+f";
        type = "plugin_action";
        command = "${quickSelectPlugin}.open";
        description = "quick select";
      }
    ];

    xdg.configFile."herdr/plugins/config/${quickSelectPlugin}/config.toml" = mkIf cfg.quickSelect.enable {
      source = tomlFormat.generate "herdr-tiny-fingers-config.toml" {
        uppercase_copy_and_paste = true;
        # Only the shared patterns, so Rex and herdr label the same things.
        enabled_builtin_patterns = [];
        patterns =
          map (p: {
            inherit (p) name regex;
            ignore_line_breaks = p.ignoreLineBreaks;
          })
          cfg.quickSelect.patterns;
      };
    };

    # herdr keeps its plugin registry in a file it rewrites, so link through the
    # CLI. `unlink` needs a running server; without one, drop the entry directly.
    home.activation.herdrQuickSelect = lib.hm.dag.entryAfter ["writeBoundary" "linkGeneration"] (
      if cfg.quickSelect.enable
      then ''
        run env ${herdrEnv} plugin link ${quickSelectRoot} >/dev/null \
          || warnEcho "herdr: could not link the quick select plugin"
      ''
      else ''
        registry=${lib.escapeShellArg "${config.xdg.configHome}/herdr/plugins.json"}
        ours='.plugin_id == "${quickSelectPlugin}" and (.plugin_root | startswith("/nix/store/"))'
        if [[ -f $registry ]] && ${lib.getExe pkgs.jq} -e "any(.[]; $ours)" "$registry" >/dev/null; then
          if ! run env ${herdrEnv} plugin unlink ${quickSelectPlugin} >/dev/null 2>&1; then
            if [[ ! -v DRY_RUN ]]; then
              ${lib.getExe pkgs.jq} "map(select($ours | not))" "$registry" >"$registry.tmp"
              mv -f -- "$registry.tmp" "$registry"
            fi
          fi
        fi
      ''
    );

    modules.ai.registry.skills = mkIf cfg.installSkill {
      herdr.source = herdrSkill;
    };

    xdg.configFile."herdr/config.toml".source = tomlFormat.generate "herdr-config.toml" (lib.recursiveUpdate cfg.settings (lib.optionalAttrs (cfg.commands != []) {
      keys.command = (cfg.settings.keys.command or []) ++ cfg.commands;
    }));
  };
}
