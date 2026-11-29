{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.agents.herdr-app;
  jsonFormat = pkgs.formats.json {};
  settingsFile = jsonFormat.generate "herdr-app-settings.json" cfg.settings;
  keysFile = jsonFormat.generate "herdr-app-keys.json" cfg.keybindings;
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
            "ctrl-space h" = "pane.go:left";
            "ctrl-space j" = "pane.go:down";
            "ctrl-space k" = "pane.go:up";
            "ctrl-space l" = "pane.go:right";
            "ctrl-space v" = "pane.split:right";
            "ctrl-space s" = "pane.split:down";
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
    home.packages = [cfg.package cfg.corePackage];

    # Keep these writable: the desktop app edits settings interactively.
    # Nix owns only the explicitly configured fields and key bindings.
    home.activation.herdrAppSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
      _dir="${config.xdg.configHome}/herdr-app"
      mkdir -p "$_dir"
      for _pair in 'settings.json:${settingsFile}' 'keys.json:${keysFile}'; do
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

    xdg.configFile."herdr-app/themes/tokyo-night.json".source = ./tokyo-night.json;
  };
}
