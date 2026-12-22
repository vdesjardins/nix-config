{
  flake,
  system,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  root = flake.outPath + "/home/modules/modules";
  result = harness.checkModule {
    name = "hunk";
    module = ../default.nix;
    optionPath = ["modules" "ai" "plugins" "hunk"];
    explicitDeps = map (p: root + "/${p}") [
      "ai/registry"
      "shell/tools/rex"
      "shell/nushell"
      "ai/agents/herdr"
      "ai/agents/antigravity"
      "ai/agents/codex"
      "ai/agents/claude-code"
      "ai/tools/diagnose-crash"
    ];
    extraProjection = c: {
      actions = map (cmd: cmd.command) c.modules.ai.agents.herdr.commands;
      palette = lib.optional (lib.hasInfix "hunk_review" c.modules.shell.tools.rex.extraConfig) "hunk_review";
    };
  };
in {
  systems = ["x86_64-linux"];
  assertions.independent = result.ok || throw (builtins.toJSON result);
  checks.integration =
    pkgs.runCommand "hunk-launcher-check" {
      nativeBuildInputs = [cfg.programs.rex.package pkgs.jq pkgs.git];
      REX_CONFIG = cfg.xdg.configFile."rex/init.lua".source;
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME" bin
      rex config check --json | jq -e 'any(.actions[]; .name == "hunk_review")'
      grep -Fq 'prefix+alt+h' ${cfg.xdg.configFile."herdr/config.toml".source}
      for root in ${lib.escapeShellArgs (map (lib.removePrefix "${cfg.home.homeDirectory}/") (lib.attrValues cfg.modules.ai.registry.roots))}; do
        for skill in hunk-split hunk-review; do
          path=${cfg.home-files}/"$root/$skill"
          test -L "$path" || test -L "$path/SKILL.md"
          grep -Fx "name: $skill" "$path/SKILL.md"
        done
      done
      git init 'a repo'
      export PATH="$PWD/bin:$PATH"
      cp ${../tests/mock-herdr.sh} bin/herdr
      cp ${../tests/mock-hunk.sh} bin/hunk
      chmod +x bin/*
      patchShebangs bin
      HERDR_ENV=1 bash -eu -o pipefail ${../hunk-split.sh} 'a repo' | jq -e --arg repo "$PWD/a repo" '.sessionId == "ours" and .repo == $repo'
      touch "$out"
    '';
}
