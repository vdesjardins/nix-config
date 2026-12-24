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
  disabled = extend {modules.ai.skills.ship-it.enable = lib.mkForce false;};
  noAntigravity = extend {modules.ai.agents.antigravity.enable = lib.mkForce false;};
  noCodex = extend {modules.ai.agents.codex.enable = lib.mkForce false;};
  noClaude = extend {modules.ai.agents.claude-code.enable = lib.mkForce false;};
  noPi = extend {modules.ai.agents.pi.enable = lib.mkForce false;};
  noOpenCode = extend {modules.ai.agents.opencode.enable = lib.mkForce false;};
  skillSource = cfg.home.file.".pi/agent/skills/ship-it".source;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    enabledByDefaultInRole =
      cfg.modules.ai.skills.ship-it.enable
      && builtins.hasAttr ".pi/agent/skills/ship-it" cfg.home.file
      && builtins.hasAttr "opencode/skills/ship-it" cfg.xdg.configFile
      && !(builtins.hasAttr "opencode/skill/ship-it" cfg.xdg.configFile);

    disabledRemovesContributions =
      !(builtins.hasAttr ".pi/agent/skills/ship-it" disabled.home.file)
      && !(builtins.hasAttr ".gemini/antigravity-cli/skills/ship-it" disabled.home.file)
      && !(builtins.hasAttr ".agents/skills/ship-it" disabled.home.file)
      && !(builtins.hasAttr ".claude/skills/ship-it" disabled.home.file)
      && !(builtins.hasAttr "opencode/skills/ship-it" disabled.xdg.configFile);

    disabledPreservesSiblingSkills =
      builtins.hasAttr ".pi/agent/skills/land-it" disabled.home.file
      && builtins.hasAttr ".pi/agent/skills/wrap-up" disabled.home.file;

    agentGating =
      !(builtins.hasAttr ".gemini/antigravity-cli/skills/ship-it" noAntigravity.home.file)
      && !(builtins.hasAttr ".agents/skills/ship-it" noCodex.home.file)
      && !(builtins.hasAttr ".claude/skills/ship-it" noClaude.home.file)
      && !(builtins.hasAttr ".pi/agent/skills/ship-it" noPi.home.file)
      && !(builtins.hasAttr "opencode/skills/ship-it" noOpenCode.xdg.configFile);
  };

  checks.skill-assets = pkgs.runCommand "ship-it-skill-assets" {} ''
    test -f "${skillSource}/SKILL.md"
    test ! -e "${skillSource}/default.nix"
    test ! -e "${skillSource}/tests"

    grep -q '^name: ship-it$' "${skillSource}/SKILL.md"
    grep -q '^description: ' "${skillSource}/SKILL.md"
    grep -q 'land-it' "${skillSource}/SKILL.md"
    grep -q 'wrap-up' "${skillSource}/SKILL.md"

    # The wait default belongs to wrap-up alone
    grep -q -- '--timeout' "${skillSource}/SKILL.md"
    ! grep -Eq '45.?m|2700|--timeout [0-9]' "${skillSource}/SKILL.md"

    # Verify installed symlink layout resolves SKILL.md cleanly
    mkdir -p "$TMPDIR/installed"
    ln -s "${skillSource}" "$TMPDIR/installed/ship-it"
    test -f "$TMPDIR/installed/ship-it/SKILL.md"
    grep -q '^name: ship-it$' "$TMPDIR/installed/ship-it/SKILL.md"

    touch "$out"
  '';
}
