{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.herdr-app;
  agents = config.modules.ai.agents;
  jsonFormat = pkgs.formats.json {};
  settingsFile = jsonFormat.generate "herdr-app-settings.json" cfg.settings;
  keysFile = jsonFormat.generate "herdr-app-keys.json" cfg.keybindings;
  sharedFile = jsonFormat.generate "herdr-app-shared.json" {layout = "main-hover";};
  managedJsonPairs =
    [
      "settings.json:${settingsFile}"
      "keys.json:${keysFile}"
    ]
    ++ lib.optionals cfg.hoverFocus.enable [
      "shared.json:${sharedFile}"
    ];

  mkSkill = {
    name,
    description,
    bin,
  }:
    pkgs.runCommand "${name}-skill" {} ''
      mkdir -p "$out"
      {
        cat <<'EOF'
      ---
      name: ${name}
      description: "${description}"
      ---

      EOF
        ${bin} --skill
      } > "$out/SKILL.md"
      test -s "$out/SKILL.md"
    '';

  skills = {
    herdr-core = mkSkill {
      name = "herdr-core";
      description = "Control herdr-core (hc) to run programs and coding agents in persistent terminals, send input, read output, wait on children, and manage remote machines. Use when working with hc or herdr-core.";
      bin = lib.getExe cfg.corePackage;
    };
    herdr-app = mkSkill {
      name = "herdr-app";
      description = "Drive the Herdr desktop app window (spaces, tabs, panes, layout, focus, overlays). Use when the user asks to inspect or change what is shown in herdr-app.";
      bin = lib.getExe cfg.package;
    };
  };

  agentSkillDirs = lib.filter (target: target.enable) [
    {
      enable = agents.pi.enable;
      prefix = ".pi/agent/skills";
    }
    {
      enable = agents.kiro.enable;
      prefix = ".kiro/skills";
    }
    {
      enable = agents.github-copilot-cli.enable;
      prefix = ".copilot/skills";
    }
    {
      enable = agents.claude-code.enable;
      prefix = ".claude/skills";
    }
    {
      enable = agents.codex.enable;
      prefix = ".agents/skills";
    }
    {
      enable = agents.antigravity.enable;
      prefix = ".gemini/antigravity-cli/skills";
    }
  ];

  skillHomeFiles = lib.listToAttrs (lib.concatMap (
      target:
        lib.mapAttrsToList (name: source:
          lib.nameValuePair "${target.prefix}/${name}" {
            inherit source;
          })
        skills
    )
    agentSkillDirs);

  skillNames = lib.attrNames skills;
in {
  options.modules.ai.agents.herdr-app = {
    enable = lib.mkEnableOption "Herdr desktop app for terminals and coding agents";

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app;
      description = "Herdr desktop package, including its herdr-core runtime and application launcher";
    };

    corePackage = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-core;
      description = "Herdr core exposed in the user profile for SSH and mobile clients";
    };

    installSkill = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install the built-in herdr-core and herdr-app skills generated from `--skill` for enabled coding agents";
    };

    hoverFocus.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable pane focus-follows-mouse via a custom hoverfocus mod and main-hover layout";
    };

    settings = lib.mkOption {
      inherit (jsonFormat) type;
      default = {theme = "tokyo-night";};
      description = "Settings merged into writable herdr-app/settings.json; Nix-managed fields win";
    };

    keybindings = lib.mkOption {
      inherit (jsonFormat) type;
      default = {
        global =
          {
            "ctrl-space d" = "window.close";
            "ctrl-space u" = "space.new";
            "ctrl-space w" = "mod.open:picker";
            "ctrl-space t" = "layout.toggle:sidebar";
            "ctrl-space shift-s" = "app.palette";
            "ctrl-space c" = "tab.new";
            "ctrl-space ," = "tab.rename";
            "ctrl-space p" = "tab.prev";
            "ctrl-space n" = "tab.next";
            "ctrl-space &" = "tab.close";
            "ctrl-space shift-p" = "pane.rename";
            "ctrl-space z" = "pane.zoom";
            "ctrl-space h" = "pane.go:left";
            "ctrl-space j" = "pane.go:down";
            "ctrl-space k" = "pane.go:up";
            "ctrl-space l" = "pane.go:right";
            "ctrl-space v" = "pane.split:right";
            "ctrl-space s" = "pane.split:down";
            "ctrl-alt-h" = "pane.swap:left";
            "ctrl-alt-j" = "pane.swap:down";
            "ctrl-alt-k" = "pane.swap:up";
            "ctrl-alt-l" = "pane.swap:right";
          }
          // builtins.listToAttrs (map (n: lib.nameValuePair "ctrl-space ${toString n}" "tab.select:${toString n}") (lib.range 1 9));
        terminal = {
          "ctrl-h" = "pane.go:left";
          "ctrl-j" = "pane.go:down";
          "ctrl-k" = "pane.go:up";
          "ctrl-l" = "pane.go:right";
        };
      };
      description = "Key bindings merged into writable keys.json; Ctrl-Space sequences preserve supported TUI shortcuts";
    };
  };

  config = lib.mkIf cfg.enable {
    home = {
      packages = [cfg.package cfg.corePackage];

      file = lib.mkIf cfg.installSkill skillHomeFiles;

      # Keep these writable: the desktop app edits settings interactively.
      # Nix owns only the explicitly configured fields and key bindings.
      activation.herdrAppSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
        _dir="${config.xdg.configHome}/herdr-app"
        mkdir -p "$_dir"
        for _pair in ${lib.escapeShellArgs managedJsonPairs}; do
          _name="''${_pair%%:*}"
          _source="''${_pair#*:}"
          if [ -f "$_dir/$_name" ]; then
            if [ ! -e "$_dir/$_name.before-nix" ]; then
              cp -p "$_dir/$_name" "$_dir/$_name.before-nix"
            fi
            ${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$_dir/$_name" "$_source" > "$_dir/$_name.nix-tmp" &&
              mv "$_dir/$_name.nix-tmp" "$_dir/$_name"
          else
            install -m600 "$_source" "$_dir/$_name"
          fi
        done
      '';
    };

    xdg.configFile =
      {
        "herdr-app/themes/tokyo-night.json".source = ./tokyo-night.json;
      }
      // lib.optionalAttrs cfg.hoverFocus.enable {
        "herdr-app/mods/hoverfocus/mod.json".source = ./mods/hoverfocus/mod.json;
        "herdr-app/mods/hoverfocus/main.js".source = ./mods/hoverfocus/main.js;
        "herdr-app/layouts/main-hover.json".source = ./layouts/main-hover.json;
      }
      // lib.optionalAttrs (cfg.installSkill && agents.opencode.enable) (
        lib.mapAttrs' (name: source: lib.nameValuePair "opencode/skills/${name}" {inherit source;}) skills
      );

    modules.ai.agents = lib.mkIf cfg.installSkill {
      kiro.settings.resources = lib.mkIf agents.kiro.enable (
        map (name: "skill://${config.home.homeDirectory}/.kiro/skills/${name}") skillNames
      );
      github-copilot-cli.settings.resources = lib.mkIf agents.github-copilot-cli.enable (
        map (name: "skill://${config.home.homeDirectory}/.copilot/skills/${name}") skillNames
      );
    };
  };
}
