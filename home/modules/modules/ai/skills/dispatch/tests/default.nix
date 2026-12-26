{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  homeName =
    if system == "x86_64-linux"
    then "vince@v"
    else "inf10906@FCV4TW0H2P";
  home = flake.homeConfigurations.${homeName};
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  disabled = extend {modules.ai.skills.dispatch.enable = lib.mkForce false;};
  noAntigravity = extend {modules.ai.agents.antigravity.enable = lib.mkForce false;};
  noCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
  noClaude = extend {modules.ai.agents.claude-code.enable = lib.mkForce false;};
  noPi = extend {modules.ai.agents.pi.enable = lib.mkForce false;};
  noOpenCode = extend {modules.ai.agents.opencode.enable = lib.mkForce false;};
  skillSource = cfg.home.file.".pi/agent/skills/dispatch".source;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    enabledByDefaultInRole =
      cfg.modules.ai.skills.dispatch.enable
      && builtins.any (p: (p.name or "") == "dispatch-ls") cfg.home.packages
      && builtins.hasAttr ".pi/agent/skills/dispatch" cfg.home.file
      && builtins.hasAttr "opencode/skills/dispatch" cfg.xdg.configFile
      && !(builtins.hasAttr "opencode/skill/dispatch" cfg.xdg.configFile);

    disabledRemovesContributions =
      !(builtins.any (p: (p.name or "") == "dispatch-ls") disabled.home.packages)
      && !(builtins.hasAttr ".pi/agent/skills/dispatch" disabled.home.file)
      && !(builtins.hasAttr ".gemini/antigravity-cli/skills/dispatch" disabled.home.file)
      && !(builtins.hasAttr ".agents/skills/dispatch" disabled.home.file)
      && !(builtins.hasAttr ".claude/skills/dispatch" disabled.home.file)
      && !(builtins.hasAttr "opencode/skills/dispatch" disabled.xdg.configFile);

    agentGating =
      !(builtins.hasAttr ".gemini/antigravity-cli/skills/dispatch" noAntigravity.home.file)
      && !(builtins.hasAttr ".agents/skills/dispatch" noCodex.home.file)
      && !(builtins.hasAttr ".claude/skills/dispatch" noClaude.home.file)
      && !(builtins.hasAttr ".pi/agent/skills/dispatch" noPi.home.file)
      && !(builtins.hasAttr "opencode/skills/dispatch" noOpenCode.xdg.configFile);
  };

  checks.skill-assets = pkgs.runCommand "dispatch-skill-assets" {} ''
    test -f "${skillSource}/SKILL.md"
    test -x "${skillSource}/scripts/dispatch_worktree.py"
    test -x "${skillSource}/scripts/dispatch_ls.py"
    test -f "${skillSource}/scripts/dispatch_log.py"
    for t in __init__ base beads github stubs; do
      test -f "${skillSource}/trackers/$t.py"
    done
    head -n1 "${skillSource}/scripts/dispatch_worktree.py" | grep -Eq '^#!/nix/store/[^ ]+/bin/python3'
    head -n1 "${skillSource}/scripts/dispatch_ls.py" | grep -Eq '^#!/nix/store/[^ ]+/bin/python3'
    ! grep -q 'python3 scripts/' "${skillSource}/SKILL.md"
    test ! -e "${skillSource}/default.nix"
    test ! -e "${skillSource}/tests"

    grep -q '^name: dispatch$' "${skillSource}/SKILL.md"
    grep -q 'scripts/dispatch_worktree.py' "${skillSource}/SKILL.md"
    grep -q 'dispatch-ls' "${skillSource}/SKILL.md"
    grep -q -- '--ticket' "${skillSource}/SKILL.md"

    # Verify installed symlink layout resolves SKILL.md and helpers cleanly
    mkdir -p "$TMPDIR/installed"
    ln -s "${skillSource}" "$TMPDIR/installed/dispatch"
    test -f "$TMPDIR/installed/dispatch/SKILL.md"
    ln -s "${skillSource}/scripts/dispatch_worktree.py" "$TMPDIR/installed/dispatch-helper"
    ln -s "${skillSource}/scripts/dispatch_ls.py" "$TMPDIR/installed/dispatch-ls"
    for helper in "$TMPDIR/installed/dispatch/scripts/dispatch_worktree.py" "$TMPDIR/installed/dispatch-helper"; do
      "$helper" --help | grep -q -- '--agent'
    done
    for ls_cli in "$TMPDIR/installed/dispatch/scripts/dispatch_ls.py" "$TMPDIR/installed/dispatch-ls"; do
      "$ls_cli" --help | grep -q -- '--by-agent'
    done

    touch "$out"
  '';

  checks.unit-tests =
    pkgs.runCommand "dispatch-worktree-unit-tests"
    {
      nativeBuildInputs = [
        pkgs.git
        pkgs.python3
      ];
    }
    ''
      export HOME="$TMPDIR/home"
      export DISPATCH_SCRIPT_PATH="${skillSource}/scripts/dispatch_worktree.py"
      export DISPATCH_LS_PATH="${skillSource}/scripts/dispatch_ls.py"
      mkdir -p "$HOME"
      python3 -m unittest discover -s "${./.}" -p 'test_*.py' -v
      touch "$out"
    '';
}
