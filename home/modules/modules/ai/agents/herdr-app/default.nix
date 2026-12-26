{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.herdr-app;
  quickSelect = import ../../../../../../lib/quick-select.nix {inherit lib;};
  jsonFormat = pkgs.formats.json {};
  settingsFile = jsonFormat.generate "herdr-app-settings.json" cfg.settings;
  # A single file: the app refuses a relative import that resolves outside the
  # mod's folder, which Home Manager's per-file links do.
  quickSelectMain = pkgs.runCommand "herdr-app-quickselect-main.js" {} ''
    cat ${./mods/quickselect/logic.js} > "$out"
    sed -z 's|import {[^}]*} from "./logic.js";||' ${./mods/quickselect/main.js} >> "$out"
  '';
  quickSelectKey = "ctrl-space f";
  quickSelectAction = "mod.open:quickselect";
  keysFile = jsonFormat.generate "herdr-app-keys.json" (lib.recursiveUpdate
    (lib.optionalAttrs cfg.quickSelect.enable {global.${quickSelectKey} = quickSelectAction;})
    cfg.keybindings);
  sharedFile = jsonFormat.generate "herdr-app-shared.json" {layout = "main-hover";};
  managedJsonPairs =
    [
      "settings.json:${settingsFile}"
      "keys.json:${keysFile}"
    ]
    ++ lib.optionals cfg.hoverFocus.enable [
      "shared.json:${sharedFile}"
    ];

  resize = direction: px: {
    command = "pane.resize";
    args = {inherit direction px;};
  };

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

    core.startAtLogin = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux || pkgs.stdenv.hostPlatform.isDarwin;
      description = "Start Herdr Core with the systemd user manager on Linux or at GUI login on macOS, without opening the Herdr window";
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

    quickSelect = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Bind Ctrl+Space f to a mod that labels matches on the focused terminal and copies one by its hint";
      };

      patterns = lib.mkOption {
        type = lib.types.listOf quickSelect.quickSelectPatternType;
        default = quickSelect.quickSelectPatterns;
        description = "Regular expressions whose matches get a hint";
      };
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
            "alt-h" = resize "left" 10;
            "alt-j" = resize "down" 10;
            "alt-k" = resize "up" 10;
            "alt-l" = resize "right" 10;
            "alt-shift-h" = resize "left" 50;
            "alt-shift-j" = resize "down" 50;
            "alt-shift-k" = resize "up" 50;
            "alt-shift-l" = resize "right" 50;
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
    systemd.user.services.herdr-core = lib.mkIf (cfg.core.startAtLogin && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Start Herdr Core";
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe' cfg.corePackage "hc"} server start";
        Environment = "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin";
      };
      Install.WantedBy = ["default.target"];
    };

    launchd.agents.herdr-core = lib.mkIf (cfg.core.startAtLogin && pkgs.stdenv.hostPlatform.isDarwin) {
      enable = true;
      config = {
        # The supported starter hands off to Herdr's own macOS launchd job.
        ProgramArguments = [(lib.getExe' cfg.corePackage "hc") "server" "start"];
        EnvironmentVariables.PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
        RunAtLoad = true;
      };
    };

    home = {
      packages = [cfg.package cfg.corePackage];

      # Keep these writable: the desktop app edits settings interactively.
      # Nix owns only the explicitly configured fields and key bindings.
      activation.herdrAppSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
        _dir="${config.xdg.configHome}/herdr-app"
        mkdir -p "$_dir"
        ${lib.optionalString (!cfg.quickSelect.enable) ''
          # Merging never removes a key, and this one would open a missing mod.
          if [ -f "$_dir/keys.json" ]; then
            ${lib.getExe pkgs.jq} 'if .global["${quickSelectKey}"] == "${quickSelectAction}" then del(.global["${quickSelectKey}"]) else . end' \
              "$_dir/keys.json" > "$_dir/keys.json.nix-tmp" &&
              mv "$_dir/keys.json.nix-tmp" "$_dir/keys.json"
          fi
        ''}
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

    modules.ai.registry.skills = lib.mkIf cfg.installSkill (
      lib.mapAttrs (_: source: {inherit source;}) skills
    );

    xdg.configFile =
      {
        "herdr-app/themes/tokyo-night.json".source = ./tokyo-night.json;
      }
      // lib.optionalAttrs cfg.hoverFocus.enable {
        "herdr-app/mods/hoverfocus/mod.json".source = ./mods/hoverfocus/mod.json;
        "herdr-app/mods/hoverfocus/main.js".source = ./mods/hoverfocus/main.js;
        "herdr-app/layouts/main-hover.json".source = ./layouts/main-hover.json;
      }
      // lib.optionalAttrs cfg.quickSelect.enable {
        "herdr-app/mods/quickselect/mod.json".source = ./mods/quickselect/mod.json;
        "herdr-app/mods/quickselect/main.js".source = quickSelectMain;
        "herdr-app/mods/quickselect/patterns.json".source =
          jsonFormat.generate "herdr-app-quick-select-patterns.json" cfg.quickSelect.patterns;
      };
  };
}
