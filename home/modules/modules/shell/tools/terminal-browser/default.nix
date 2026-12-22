{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.terminal-browser;
  format = pkgs.formats.json {};
  renderSettings = lib.filterAttrs (_: value: value != null) {
    "render.transport" = cfg.render.transport;
    "render.presenter" = cfg.render.presenter;
    "render.tiles" = cfg.render.tiles;
    "render.fps" = cfg.render.fps;
    "render.imageRate" = cfg.render.imageRate;
  };
  openUrl = pkgs.writeShellApplication {
    name = "terminal-browser-open-url";
    runtimeEnv.TERMINAL_BROWSER = lib.getExe cfg.package;
    text = builtins.readFile ./open-url.sh;
  };
in {
  options.modules.shell.tools.terminal-browser = {
    enable = lib.mkEnableOption "Terminal Browser, a Chromium browser drawn in the terminal";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Terminal Browser package from the pinned llm-agents input, adapted for store installs.";
      default = pkgs.callPackage ./package.nix {
        inherit (inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}) terminal-browser;
      };
      defaultText = lib.literalMD "patched `llm-agents` `terminal-browser`";
    };
    agentSkill.enable = lib.mkEnableOption "the upstream agent skill, which lets agents open pages in a split and drive the browser (`terminal-browser action`) in the registered agent targets";
    shortcuts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      example = {"page.reload" = ["ctrl+r" "f5"];};
      description = ''
        Key chords per Terminal Browser command, written to `shortcuts.json`.
        A list replaces the command's upstream chords; an empty list unbinds it.
      '';
    };
  };

  options.modules.shell.tools.terminal-browser.render = let
    nullable = type: default: description:
      lib.mkOption {
        type = lib.types.nullOr type;
        inherit default description;
      };
  in {
    transport =
      nullable (lib.types.enum ["shared" "file" "inline"]) "inline"
      "How frames reach the terminal. Inline keeps Rex's server idle where upstream's automatic shared memory saturates a core on large panes. Null leaves upstream's automatic choice. Applies to new windows.";
    presenter =
      nullable (lib.types.enum ["full" "patched" "animation"]) null
      "Image transmission format. Null leaves upstream's automatic choice. Applies to new windows.";
    tiles =
      nullable (lib.types.enum ["on" "off"]) null
      "Send image updates as non-overlapping tiles. Null leaves upstream's automatic choice.";
    fps =
      nullable (lib.types.strMatching "(display|uncapped|[1-9][0-9]*(\\.[0-9]+)?)") "30"
      "Frame rate cap: `display`, `uncapped` or a number. 30 holds steady and uses about a third less browser CPU than the display rate on large panes. Null keeps upstream's `display`.";
    imageRate =
      nullable lib.types.numbers.positive null
      "Cap on image data sent to the terminal, in MB/s. Null leaves upstream's automatic rate.";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package];
    modules = {
      ai.tools.crit.openCommand = lib.mkDefault (lib.getExe openUrl);
      shell.tools.leaf.browserPackage = lib.mkDefault cfg.package;

      # Terminal multiplexers commonly bind ctrl+l, ctrl+k and alt+k, so add a
      # second chord and keep upstream's for terminals that pass them through.
      shell.tools.terminal-browser.shortcuts = {
        "url.edit" = lib.mkDefault ["ctrl+l" "alt+d"];
        palette = lib.mkDefault ["ctrl+k" "alt+k" "alt+p"];
      };
    };
    modules.ai.registry.skills.terminal-browser = lib.mkIf cfg.agentSkill.enable {
      source = "${cfg.package}/lib/terminal-browser/skills/default/terminal-browser";
    };
    xdg.configFile."terminal-browser/shortcuts.json".source =
      format.generate "terminal-browser-shortcuts.json" cfg.shortcuts;
    # Linked only when something is set; it is read-only, so `terminal-browser
    # config set` and the in-app settings cannot save while it is.
    xdg.configFile."terminal-browser/settings.json" = lib.mkIf (renderSettings != {}) {
      source = format.generate "terminal-browser-settings.json" renderSettings;
    };
  };
}
