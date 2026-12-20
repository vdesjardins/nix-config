{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withoutHerdrApp = extend {modules.ai.agents.herdr-app.enable = lib.mkForce false;};
  globalKeys = cfg.modules.ai.agents.herdr-app.keybindings.global;
  terminalKeys = cfg.modules.ai.agents.herdr-app.keybindings.terminal;
in {
  systems = ["x86_64-linux"];
  assertions = {
    herdrAppEnabled = cfg.modules.ai.agents.herdr-app.enable;
    altHjklResizesPanes =
      globalKeys."alt-h"
      == "pane.resize:left"
      && globalKeys."alt-j" == "pane.resize:down"
      && globalKeys."alt-k" == "pane.resize:up"
      && globalKeys."alt-l" == "pane.resize:right";
    ctrlHjklFocusesPanes =
      terminalKeys."ctrl-h"
      == "pane.go:left"
      && terminalKeys."ctrl-j" == "pane.go:down"
      && terminalKeys."ctrl-k" == "pane.go:up"
      && terminalKeys."ctrl-l" == "pane.go:right";
    disablingHerdrAppRemovesManagedFiles =
      !withoutHerdrApp.modules.ai.agents.herdr-app.enable
      && !(withoutHerdrApp.xdg.configFile ? "herdr-app/themes/tokyo-night.json")
      && !(withoutHerdrApp.xdg.configFile ? "herdr-app/mods/hoverfocus/main.js")
      && !(withoutHerdrApp.home.activation ? herdrAppSettings);
  };
  checks.herdrAppKeysMerge = pkgs.runCommand "herdr-app-keys-merge-check" {} ''
    work="$(mktemp -d)"
    cat > "$work/existing-keys.json" <<'EOF'
    {
      "global": {
        "alt-h": "pane.go:left",
        "alt-j": "pane.go:down",
        "alt-k": "pane.go:up",
        "alt-l": "pane.go:right",
        "f2": "tab.rename"
      },
      "terminal": {
        "ctrl-shift-c": "terminal.copy"
      }
    }
    EOF
    ${lib.getExe pkgs.jq} -s '.[0] * .[1]' \
      "$work/existing-keys.json" \
      ${(pkgs.formats.json {}).generate "herdr-app-test-keys.json" cfg.modules.ai.agents.herdr-app.keybindings} \
      > "$work/merged.json"
    ${lib.getExe pkgs.jq} -e '
      .global["alt-h"] == "pane.resize:left"
      and .global["alt-j"] == "pane.resize:down"
      and .global["alt-k"] == "pane.resize:up"
      and .global["alt-l"] == "pane.resize:right"
      and .global["f2"] == "tab.rename"
      and .terminal["ctrl-h"] == "pane.go:left"
      and .terminal["ctrl-shift-c"] == "terminal.copy"
    ' "$work/merged.json" >/dev/null
    touch "$out"
  '';
}
