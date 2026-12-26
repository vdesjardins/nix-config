{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  inherit (cfg.modules.ai.agents.herdr) quickSelect;
  herdrKeys = cfg.modules.ai.agents.herdr.settings.keys;
  plugin = "hotchpotch.herdr-tiny-fingers";
  pluginConfig = "herdr/plugins/config/${plugin}/config.toml";
  withoutQuickSelect = extend {modules.ai.agents.herdr.quickSelect.enable = lib.mkForce false;};
  withoutHerdr = extend {modules.ai.agents.herdr.enable = lib.mkForce false;};
  withoutRex = extend {modules.shell.tools.rex.enable = lib.mkForce false;};
  boundIn = c: lib.filter (command: command.command == "${plugin}.open") c.modules.ai.agents.herdr.commands;

  # The activation script, run against the real CLI with a scratch config home.
  # Rewritten in the text: moving xdg.configHome breaks unrelated modules.
  activation = name: c:
    pkgs.writeText "herdr-quick-select-${name}.sh"
    (lib.replaceStrings [cfg.xdg.configHome] ["/build/config"] c.home.activation.herdrQuickSelect.data);
in {
  systems = ["x86_64-linux"];
  assertions = {
    ctrlAltHjklSwapsPanes =
      herdrKeys.swap_pane_left
      == "ctrl+alt+h"
      && herdrKeys.swap_pane_down == "ctrl+alt+j"
      && herdrKeys.swap_pane_up == "ctrl+alt+k"
      && herdrKeys.swap_pane_right == "ctrl+alt+l";
    resizeModeKept = lib.hasAttr "resize_mode" herdrKeys;
    quickSelectBoundOnPrefixF = map (command: command.key) (boundIn cfg) == ["prefix+f"];
    quickSelectConfigured = cfg.xdg.configFile ? ${pluginConfig};
    disablingQuickSelectRemovesBindingAndConfig =
      boundIn withoutQuickSelect
      == []
      && !(withoutQuickSelect.xdg.configFile ? ${pluginConfig})
      && withoutQuickSelect.xdg.configFile ? "herdr/config.toml";
    disablingHerdrRemovesQuickSelect =
      !(withoutHerdr.xdg.configFile ? ${pluginConfig}) && !(withoutHerdr.home.activation ? herdrQuickSelect);
    quickSelectDoesNotDependOnRex =
      boundIn withoutRex == boundIn cfg && withoutRex.xdg.configFile ? ${pluginConfig};
    quickSelectPatternsMatchRex = quickSelect.patterns == cfg.modules.shell.tools.rex.quickSelect.patterns;
  };
  checks = {
    herdrQuickSelect =
      pkgs.runCommand "herdr-quick-select-check" {nativeBuildInputs = [pkgs.jq pkgs.ripgrep pkgs.yj];} ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        run() { "$@"; }
        warnEcho() { echo "$*" >&2; return 1; }
        registry=/build/config/herdr/plugins.json
        linked() { jq -r '.[].plugin_id' "$registry"; }

        source ${activation "enabled" cfg}
        source ${activation "enabled-again" cfg}
        test "$(linked)" = ${plugin}
        root=$(jq -r '.[0].plugin_root' "$registry")
        test -x "$root/target/release/herdr-tiny-fingers"

        # No server is running, so this takes the registry fallback.
        source ${activation "disabled" withoutQuickSelect}
        test -z "$(linked)"

        # herdr compiles these with the Rust regex crate, as ripgrep does.
        yj -tj <${cfg.xdg.configFile.${pluginConfig}.source} >plugin.json
        jq -e '.enabled_builtin_patterns == [] and .uppercase_copy_and_paste' plugin.json
        jq -c '.patterns[].regex' plugin.json | while read -r encoded; do
          status=0
          rg -U -e "$(jq -r . <<<"$encoded")" /dev/null || status=$?
          test "$status" -eq 1
        done
        touch "$out"
      '';
  };
}
