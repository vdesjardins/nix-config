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
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    installedOnV = lib.elem package cfg.home.packages;
    disableRemovesPackage = !(lib.elem package disabled.home.packages);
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
      touch "$out"
    '';
}
