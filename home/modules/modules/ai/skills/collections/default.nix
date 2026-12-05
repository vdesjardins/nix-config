{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.skills.collections;
  catalog = import ./catalog.nix;
  resolve = import ./resolve.nix {inherit lib;};
  selected = resolve {
    inherit catalog;
    inherit (cfg) selections;
  };
  sources = {
    mattpocock = "${cfg.packages.mattpocock}/share/mattpocock-skills";
    pstack = "${cfg.packages.pstack}/share/pstack-skills";
    addy = "${cfg.packages.addy}/share/addy-agent-skills";
  };

  bundle = pkgs.runCommand "curated-agent-skills" {nativeBuildInputs = [pkgs.python3];} ''
    mkdir -p $out/skills $out/licenses
    ${lib.concatMapStringsSep "\n" (collection: ''
      cp ${sources.${collection}}/LICENSE $out/licenses/${collection}
    '') (lib.unique (map (item: item.collection) selected))}
    ${lib.concatMapStringsSep "\n" (item: ''
        test -f ${sources.${item.collection}}/${item.spec.path}/SKILL.md
        cp -rL ${sources.${item.collection}}/${item.spec.path} $out/skills/${item.name}
      '')
      selected}
    # A machine-readable inventory also makes dependency expansion inspectable.
    cp ${pkgs.writeText "skill-collections-manifest.json" (builtins.toJSON (map (item: {
        inherit (item) collection name;
        inherit (item.spec) path;
      })
      selected))} $out/manifest.json
    python ${./tests/validate-bundle.py} $out
  '';

  # Every integration belongs to this feature, not to another agent's files.
  agents = config.modules.ai.agents;
  targets = lib.filter (target: target.enable) [
    {
      enable = agents.pi.enable;
      path = ".pi/agent/skills";
    }
    {
      enable = agents.kiro.enable;
      path = ".kiro/skills";
    }
    {
      enable = agents.github-copilot-cli.enable;
      path = ".copilot/skills";
    }
    {
      enable = agents.claude-code.enable;
      path = ".claude/skills";
    }
    {
      enable = agents.codex.enable;
      path = ".agents/skills";
    }
    {
      enable = agents.antigravity.enable;
      path = ".gemini/antigravity-cli/skills";
    }
  ];
  skillFiles = base:
    lib.listToAttrs (map (item:
      lib.nameValuePair "${base}/${item.name}" {
        source = "${bundle}/skills/${item.name}";
      })
    selected);
  resources = base: map (item: "skill://${config.home.homeDirectory}/${base}/${item.name}") selected;
in {
  options.modules.ai.skills.collections = {
    enable = lib.mkEnableOption "curated portable engineering skill collections";

    selections = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      example = {mattpocock = ["diagnosing-bugs" "retro"];};
      description = "Skills to discover per collection; required companions are included automatically. See catalog.nix for audited entries.";
    };

    packages = {
      mattpocock = lib.mkPackageOption my-packages "mattpocock-skills" {};
      pstack = lib.mkPackageOption my-packages "pstack-skills" {};
      addy = lib.mkPackageOption my-packages "addy-agent-skills" {};
    };

    bundle = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = bundle;
      description = "Selected skill bundle and its manifest, for inspection and validation";
    };
  };

  config = lib.mkIf cfg.enable {
    home.file = lib.foldl' (files: target: files // skillFiles target.path) {} targets;
    xdg.configFile = lib.mkIf agents.opencode.enable (skillFiles "opencode/skills");

    modules.ai.agents = {
      kiro.settings.resources = lib.mkIf agents.kiro.enable (resources ".kiro/skills");
      github-copilot-cli.settings.resources = lib.mkIf agents.github-copilot-cli.enable (resources ".copilot/skills");
    };
  };
}
