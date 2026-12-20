{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.skillspector;

  xdgConfigRel = lib.removePrefix "${config.home.homeDirectory}/" config.xdg.configHome;

  registryRoots =
    map (lib.removePrefix "${config.home.homeDirectory}/")
    (builtins.attrValues (config.modules.ai.registry.roots or {}));

  skillDirs = lib.unique (lib.sort builtins.lessThan (
    registryRoots
    ++ [
      # Transitional legacy OpenCode root while unmigrated providers still write here (review in nix-pi0.5).
      "${xdgConfigRel}/opencode/skill"
    ]
  ));

  # Group files by installed skill, not by source file. A declaration at the
  # root represents an entire collection. Identical layouts across agent roots
  # share a check, including skills composed of several home.file entries.
  files = lib.filter (file: file.enable) (builtins.attrValues config.home.file);
  layouts = lib.concatMap (root: let
    entries = lib.filter (file: file.target == root || lib.hasPrefix (root + "/") file.target) files;
    collection = lib.any (file: file.target == root) entries;
    labelFor = file:
      if collection
      then root
      else root + "/" + builtins.head (lib.splitString "/" (lib.removePrefix (root + "/") file.target));
    groups = lib.groupBy labelFor entries;
  in
    lib.mapAttrsToList (label: members: {
      inherit label collection;
      mcpOnlyPlugin = label == ".claude/skills/claude-code-home-manager";
      entries =
        map (file: {
          target =
            if file.target == label
            then ""
            else lib.removePrefix (label + "/") file.target;
          source = toString (config.lib.file.sourceStorePath file);
        })
        members;
    })
    groups)
  skillDirs;
  uniqueSkills = lib.attrValues (lib.foldl' (acc: layout: let
    key = builtins.hashString "sha256" (builtins.toJSON (removeAttrs layout ["label"]));
  in
    acc // {${key} = acc.${key} or layout;}) {}
  layouts);

  baseFlags =
    lib.filter (arg: arg != "--max-skills" && !(lib.hasPrefix "--max-skills=" arg) && builtins.match "[0-9]+" arg == null) cfg.extraArgs
    ++ lib.optional cfg.failOnFindings "--fail-on-findings";

  mkSkillCheck = item:
    pkgs.runCommand "skillspector-${lib.strings.sanitizeDerivationName (baseNameOf item.label)}" {
      manifest = builtins.toJSON item;
      passAsFile = ["manifest"];
      target = item.label;
      collection =
        if item.collection
        then "1"
        else "0";
      python = lib.getExe pkgs.python3;
      stage = ./skillspector-stage.py;
      scanner = lib.getExe cfg.package;
      reporter = ./skillspector-report.py;
      block =
        if cfg.failOnUnsafe
        then "1"
        else "0";
      verbose =
        if cfg.verboseReports
        then "1"
        else "0";
      threshold = cfg.reportThreshold;
    } ''
      bash ${./skillspector-build.sh} ${lib.escapeShellArgs baseFlags}
    '';

  skillChecks = map mkSkillCheck uniqueSkills;

  skillspectorReport = pkgs.runCommand "skillspector-report" {} ''
    mkdir -p "$out/share/skillspector"
    : > "$out/share/skillspector/report.txt"
    ${lib.concatMapStringsSep "\n" (check: "cat ${check} >> \"$out/share/skillspector/report.txt\"") skillChecks}
  '';
in {
  imports = [
    (lib.mkRenamedOptionModule
      ["modules" "ai" "tools" "skillspector" "scanOnActivation"]
      ["modules" "ai" "tools" "skillspector" "scanOnBuild"])
  ];

  options.modules.ai.tools.skillspector = {
    enable = mkEnableOption "NVIDIA SkillSpector - security scanner for AI agent skills";

    package = mkOption {
      type = types.package;
      default = my-packages.skillspector;
      description = "The skillspector package to use";
    };

    scanOnBuild = mkOption {
      type = types.bool;
      default = true;
      description = "Scan generated Home Manager skills (cached per skill at Nix build time) before linking them into $HOME";
    };

    failOnUnsafe = mkOption {
      type = types.bool;
      default = true;
      description = "Abort the Home Manager build if SkillSpector recommendation is neither SAFE nor CAUTION";
    };

    failOnFindings = mkOption {
      type = types.bool;
      default = false;
      description = "Abort the Home Manager build if SkillSpector reports any active findings";
    };

    reportThreshold = mkOption {
      type = types.enum ["CAUTION" "DO_NOT_INSTALL"];
      default = "CAUTION";
      description = "Lowest skill recommendation to display; does not change build blocking";
    };

    verboseReports = mkEnableOption "print full SkillSpector JSON reports to stderr (may contain private skill contents)";

    extraArgs = mkOption {
      type = types.listOf types.str;
      default = ["--no-llm"];
      description = "Extra arguments passed to skillspector scan";
    };
  };

  config = mkIf cfg.enable {
    home.packages =
      [cfg.package]
      ++ lib.optional cfg.scanOnBuild skillspectorReport;
  };
}
