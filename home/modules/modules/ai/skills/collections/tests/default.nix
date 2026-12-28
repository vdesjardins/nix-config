{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  # These are the existing, evaluable Linux and macOS integration fixtures.
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName}.config;
  fixture = import ./module.nix {inherit flake pkgs system;};
  bundle = home.modules.ai.skills.collections.bundle;
  pi = home.modules.ai.agents.pi.package;
  present = name: builtins.hasAttr ".pi/agent/skills/${name}" home.home.file;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions =
    fixture.assertions
    // {
      resolver = import ./resolve.nix {inherit lib;} == [];
      roleSelectionsForwarded =
        home.modules.ai.skills.collections.selections
        == home.roles.ai.tools.skills.collections.selections;
      defaultsInstalled = lib.all present [
        "diagnosing-bugs"
        "improve-codebase-architecture"
        "grilling"
        "prototype"
        "to-questionnaire"
        "wayfinder"
        "writing-for-agents"
        "wizard"
        "ketchup-video"
        "ketchup"
        "teach"
        "technical-writing"
        "blast-radius"
        "tdd"
        "correct"
        "sharpen"
        "reframe"
        "in-your-own-words"
        "create-verification-skill"
        "maintain-verification-skill"
        "create-formal-verification-skill"
        "maintain-formal-verification-skill"
        "statechart"
        "to-spec"
        "to-tickets"
        "implement-spec"
        "implement"
        "triage"
        "research"
        "ask-matt"
      ];
      excludedSkillsNotInstalled = !(lib.any present ["typescript-best-practices" "poteto-mode" "using-agent-skills"]);
    };
  checks = {
    installed-layout = fixture.installedLayout;
    # Building the bundle runs its local-link/resource validator.
    resources = bundle;
    companion-links = pkgs.runCommand "collection-companion-links" {nativeBuildInputs = [pkgs.python3];} ''
      mkdir discovery
      ln -s ${bundle}/skills/{bro,ketchup} discovery/
      grep -F '../bro/SKILL.md' discovery/ketchup/SKILL.md
      grep -Fx 'name: bro' discovery/ketchup/../bro/SKILL.md
      cp -r ${bundle} installed
      chmod -R u+w installed/skills/ketchup
      ln -s ../../manifest.json installed/skills/ketchup/escape
      printf '[companion](../bro/SKILL.md)\n' > installed/skills/ketchup/probe.md
      python ${./validate-bundle.py} installed
      for target in ../why/SKILL.md ../diagnosing-bugs/SKILL.md ../../manifest.json escape; do
        printf '[unexpected](%s)\n' "$target" > installed/skills/ketchup/probe.md
        if python ${./validate-bundle.py} installed >log 2>&1; then exit 1; fi
        grep -F "disallowed $target" log
      done
      touch $out
    '';
    pi-discovery =
      pkgs.runCommand "skill-collections-pi-discovery" {
        nativeBuildInputs = [pkgs.nodejs];
      } ''
        node ${./pi-discovery.mjs} \
          ${pi}/lib/pi/node_modules/@earendil-works/pi-coding-agent/dist/core/skills.js \
          ${bundle}
        touch $out
      '';
  };
}
