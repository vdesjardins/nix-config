{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  modulesRoot = flake.outPath + "/home/modules/modules";
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "terminal-browser";
    module = ../default.nix;
    optionPath = ["modules" "shell" "tools" "terminal-browser"];
    explicitDeps = map (id: modulesRoot + "/${id}") [
      "shell/tools/leaf"
      "shell/tools/rex"
      "ai/registry"
      "ai/tools/crit"
      "ai/agents/antigravity"
      "ai/agents/codex"
      "ai/agents/claude-code"
      "ai/tools/diagnose-crash"
      "shell/nushell"
    ];
  };
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  inherit (cfg.modules.shell.tools.terminal-browser) package;
  disabled =
    (home.extendModules {
      modules = [{modules.shell.tools.terminal-browser.enable = lib.mkForce false;}];
    }).config;
  rendered =
    (home.extendModules {
      modules = [
        {
          modules.shell.tools.terminal-browser.render = {
            transport = "inline";
            fps = "30";
            imageRate = 4;
          };
        }
      ];
    }).config;
  nullRender =
    (home.extendModules {
      modules = [
        {
          modules.shell.tools.terminal-browser.render = {
            transport = null;
            fps = null;
          };
        }
      ];
    }).config;
  withoutSkill =
    (home.extendModules {
      modules = [{modules.shell.tools.terminal-browser.agentSkill.enable = lib.mkForce false;}];
    }).config;
  skillSource = cfg.modules.ai.registry.skills.terminal-browser.source;
  shortcutsFile = "terminal-browser/shortcuts.json";
  settingsFile = "terminal-browser/settings.json";
  openCommand = cfg.modules.ai.tools.crit.openCommand;
  rexInit = cfg.modules.shell.tools.rex.config + cfg.modules.shell.tools.rex.extraConfig;
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    installedOnV = lib.elem package cfg.home.packages;
    disableRemovesPackage = !(lib.elem package disabled.home.packages);
    disableRemovesShortcuts = !(disabled.xdg.configFile ? ${shortcutsFile});
    defaultRenderIsInline =
      builtins.fromJSON (builtins.readFile cfg.xdg.configFile.${settingsFile}.source)
      == {
        "render.transport" = "inline";
        "render.fps" = "30";
      };
    nullRenderWritesNoSettingsFile = !(nullRender.xdg.configFile ? ${settingsFile}) || !(nullRender.xdg.configFile.${settingsFile}.enable or true);
    disableRemovesSettings = !(disabled.xdg.configFile ? ${settingsFile});
    renderWritesOnlySetKeys =
      builtins.fromJSON (builtins.readFile rendered.xdg.configFile.${settingsFile}.source)
      == {
        "render.transport" = "inline";
        "render.fps" = "30";
        "render.imageRate" = 4;
      };
    skillRegisteredOnV = skillSource == "${package}/lib/terminal-browser/skills/default/terminal-browser";
    skillOptionOffRegistersNothing = !(withoutSkill.modules.ai.registry.skills ? terminal-browser);
    disableUnregistersSkill = !(disabled.modules.ai.registry.skills ? terminal-browser);
    skillOffKeepsPackage = lib.elem package withoutSkill.home.packages;
    registersCritOpenerOnV = lib.hasSuffix "/bin/terminal-browser-open-url" openCommand;
    disableUnregistersCritOpener = disabled.modules.ai.tools.crit.openCommand == null;
    addedChordsUnboundInRexOnV = lib.all (chord: !(lib.hasInfix ''"${chord}"'' rexInit)) ["alt+d" "alt+p"];
  };

  checks.runtime =
    pkgs.runCommand "terminal-browser-runtime-check" {
      nativeBuildInputs = [package pkgs.nodejs];
      dist = "${package}/lib/terminal-browser";
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME/.claude" "$HOME/.codex"
      terminal-browser --version | grep -F ${package.version}

      # An ordinary command must not trigger upstream's first-launch setup.
      terminal-browser config >/dev/null 2>&1 || true
      test -z "$(find "$HOME" -path '*skills*')"
      test ! -e "$HOME/.local/state/terminal-browser/setup-version"

      mkdir -p "$HOME/.config/terminal-browser"
      ln -s ${cfg.xdg.configFile.${shortcutsFile}.source} "$HOME/.config/${shortcutsFile}"
      test "$(terminal-browser config get shortcuts.url.edit)" = ctrl+l,alt+d
      test "$(terminal-browser config get shortcuts.palette)" = ctrl+k,alt+k,alt+p

      ln -s ${rendered.xdg.configFile.${settingsFile}.source} "$HOME/.config/${settingsFile}"
      test "$(terminal-browser config get render.transport)" = inline
      test "$(terminal-browser config get render.fps)" = 30
      test "$(terminal-browser config get render.imageRate)" = 4
      test "$(terminal-browser config get render.tiles)" = auto
      rm "$HOME/.config/${settingsFile}"

      ! terminal-browser upgrade 2> upgrade.log
      grep -F 'managed by Nix' upgrade.log

      cat > identity.js <<'JS'
      const source = require("fs").readFileSync(process.argv[2], "utf8");
      const body = source.match(/function stableIdentity\(\w+\) \{[\s\S]*?\n\}/)[0];
      const identity = eval(`(''${body})`);
      const at = (hash) => identity(`/nix/store/''${hash}-terminal-browser/lib/terminal-browser`);
      require("assert").strictEqual(at("aaaa"), at("bbbb"));
      JS
      node identity.js "$dist/cli/dist/main.js"
      node identity.js "$dist/browser/dist/main.js"
      # Stand in for Rex to see what the registered opener asks it to do.
      mkdir stub
      printf '#!${pkgs.runtimeShell}\nprintf "%%s\\n" "$@" > "$TMPDIR/rex-args"\n' > stub/rex
      chmod +x stub/rex
      if env -u REX_BLOCK PATH="$PWD/stub:$PATH" ${openCommand} http://127.0.0.1:1; then exit 1; fi
      test ! -e rex-args
      REX_BLOCK=block:1 PATH="$PWD/stub:$PATH" ${openCommand} http://127.0.0.1:1
      printf '%s\n' split -b block:1 -- ${lib.getExe package} open http://127.0.0.1:1 | diff - rex-args

      grep -Fqx 'name: terminal-browser' ${skillSource}/SKILL.md

      touch "$out"
    '';
}
