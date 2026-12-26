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
  withoutCoreStartup = extend {modules.ai.agents.herdr-app.core.startAtLogin = lib.mkForce false;};
  coreService = cfg.systemd.user.services.herdr-core;
  mac = flake.homeConfigurations."vince@dev-mac";
  macWithout = settings: (mac.extendModules {modules = [settings];}).config.launchd.agents;
  macAgents = mac.config.launchd.agents;
  globalKeys = cfg.modules.ai.agents.herdr-app.keybindings.global;
  terminalKeys = cfg.modules.ai.agents.herdr-app.keybindings.terminal;
  resize = direction: px: {
    command = "pane.resize";
    args = {inherit direction px;};
  };
in {
  systems = ["x86_64-linux"];
  assertions = {
    herdrAppEnabled = cfg.modules.ai.agents.herdr-app.enable;
    darwinStartsOnlyCore =
      macAgents.herdr-core.enable
      && macAgents.herdr-core.config.RunAtLoad
      && lib.drop 1 macAgents.herdr-core.config.ProgramArguments == ["server" "start"]
      && !(macAgents ? herdr-app);
    darwinCoreStartupCanBeDisabled =
      !(macWithout {modules.ai.agents.herdr-app.core.startAtLogin = lib.mkForce false;} ? herdr-core)
      && !(macWithout {modules.ai.agents.herdr-app.enable = lib.mkForce false;} ? herdr-core);
    linuxStartsOnlyCore =
      coreService.Install.WantedBy
      == ["default.target"]
      && coreService.Service.Type == "oneshot"
      && coreService.Service.ExecStart == ["${lib.getExe' cfg.modules.ai.agents.herdr-app.corePackage "hc"} server start"]
      && !(cfg.systemd.user.services ? herdr-app);
    linuxCoreStartupCanBeDisabled =
      !(withoutCoreStartup.systemd.user.services ? herdr-core)
      && !(withoutHerdrApp.systemd.user.services ? herdr-core);
    altHjklResizesPanes =
      lib.all ({
        key,
        direction,
      }:
        globalKeys."alt-${key}"
        == resize direction 10
        && globalKeys."alt-shift-${key}" == resize direction 50)
      [
        {
          key = "h";
          direction = "left";
        }
        {
          key = "j";
          direction = "down";
        }
        {
          key = "k";
          direction = "up";
        }
        {
          key = "l";
          direction = "right";
        }
      ];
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
      .global["alt-h"] == {command: "pane.resize", args: {direction: "left", px: 10}}
      and .global["alt-j"] == {command: "pane.resize", args: {direction: "down", px: 10}}
      and .global["alt-k"] == {command: "pane.resize", args: {direction: "up", px: 10}}
      and .global["alt-l"] == {command: "pane.resize", args: {direction: "right", px: 10}}
      and .global["alt-shift-h"] == {command: "pane.resize", args: {direction: "left", px: 50}}
      and .global["alt-shift-j"] == {command: "pane.resize", args: {direction: "down", px: 50}}
      and .global["alt-shift-k"] == {command: "pane.resize", args: {direction: "up", px: 50}}
      and .global["alt-shift-l"] == {command: "pane.resize", args: {direction: "right", px: 50}}
      and .global["f2"] == "tab.rename"
      and .terminal["ctrl-h"] == "pane.go:left"
      and .terminal["ctrl-shift-c"] == "terminal.copy"
    ' "$work/merged.json" >/dev/null
    touch "$out"
  '';
}
