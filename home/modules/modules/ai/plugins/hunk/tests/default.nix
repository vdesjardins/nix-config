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
      grep -Fq 'Split reviews refresh automatically' ${../SKILL.md}
      for root in ${lib.escapeShellArgs (map (lib.removePrefix "${cfg.home.homeDirectory}/") (lib.attrValues cfg.modules.ai.registry.roots))}; do
        for skill in hunk-split hunk-review; do
          path=${cfg.home-files}/"$root/$skill"
          test -L "$path" || test -L "$path/SKILL.md"
          grep -Fx "name: $skill" "$path/SKILL.md"
          if [[ $skill == hunk-split ]]; then
            cmp ${../SKILL.md} "$path/SKILL.md"
          fi
        done
      done
      git init 'a repo'
      export PATH="$PWD/bin:$PATH"
      cp ${../tests/mock-herdr.sh} bin/herdr
      cp ${../tests/mock-hunk.sh} bin/hunk
      chmod +x bin/*
      patchShebangs bin
      export HERDR_ENV=1 HUNK_SPLIT_SCRIPT=${../hunk-split.sh}
      repo="$PWD/a repo"
      check_view() {
        local view=$1 note=$2
        shift 2
        EXPECTED_VIEW="$view" bash -eu -o pipefail "$HUNK_SPLIT_SCRIPT" "$@" "$repo" 2>notice |
          jq -e --arg repo "$repo" '.sessionId == "ours" and .repo == $repo'
        if [[ $note == mixed ]]; then
          grep -Fq 'unstaged and untracked changes are left out, including any later edits to staged files' notice
          test "$(wc -l <notice)" -eq 1
        else
          test ! -s notice
        fi
      }

      check_view --worktree none # unborn, empty index
      echo initial >"$repo/tracked"
      echo initial >"$repo/other"
      git -C "$repo" add tracked other
      check_view --staged none # first commit, new staged files
      git -C "$repo" -c user.name=Test -c user.email=test@example.com commit -m initial
      check_view --worktree none # clean index with HEAD
      echo ignored >"$repo/.git/info/exclude"
      touch "$repo/ignored"
      echo edit >>"$repo/tracked"
      check_view --worktree none # unstaged only
      git -C "$repo" add tracked
      check_view --staged none # staged only; ignored file does not count
      echo edit >>"$repo/other"
      check_view --staged mixed
      git -C "$repo" restore other
      echo restaged >>"$repo/tracked"
      git -C "$repo" add tracked
      echo later >>"$repo/tracked"
      check_view --staged mixed
      check_view --worktree none --worktree
      check_view --staged none --staged
      EXPECTED_WATCH=--no-watch check_view --worktree none --no-watch --worktree
      EXPECTED_WATCH=--no-watch check_view --staged none --no-watch --staged
      git -C "$repo" restore --staged --worktree tracked
      echo new >"$repo/new"
      check_view --worktree none # untracked only
      git -C "$repo" add -N new
      check_view --worktree none # intent-to-add only
      echo other >"$repo/added"
      git -C "$repo" add added
      check_view --staged mixed # actual staged plus intent-to-add
      git -C "$repo" reset -- new
      check_view --staged mixed # actual staged plus untracked
      rm "$repo/new"
      check_view --staged none # new staged file with HEAD
      (cd "$repo"; EXPECTED_VIEW=--staged bash -eu -o pipefail "$HUNK_SPLIT_SCRIPT" --in-pane)
      touch "$out"
    '';
}
