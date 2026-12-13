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

  skillDirs = [
    ".agents/skills"
    ".claude/skills"
    ".codex/skills"
    "${xdgConfigRel}/opencode/skill"
    "${xdgConfigRel}/opencode/skills"
    ".gemini/antigravity-cli/skills"
    ".pi/agent/skills"
  ];

  # Collect enabled home.file entries under configured skill roots and
  # deduplicate by content-addressed store path so each unique skill is
  # scanned once at Nix build time and cached in /nix/store.
  skillEntries = lib.filter (
    file:
      file.enable
      && lib.any (dir: file.target == dir || lib.hasPrefix "${dir}/" file.target) skillDirs
  ) (builtins.attrValues config.home.file);

  uniqueSkills = lib.attrValues (
    lib.foldl' (
      acc: file: let
        src = config.lib.file.sourceStorePath file;
        key = builtins.unsafeDiscardStringContext (toString src);
      in
        if acc ? ${key}
        then acc
        else
          acc
          // {
            ${key} = {
              inherit src;
              label = file.target;
              safeName = lib.strings.sanitizeDerivationName (baseNameOf file.target);
            };
          }
    ) {}
    skillEntries
  );

  baseFlags =
    lib.filter (arg: arg != "--max-skills" && !(lib.hasPrefix "--max-skills=" arg) && builtins.match "[0-9]+" arg == null) cfg.extraArgs
    ++ lib.optional cfg.failOnFindings "--fail-on-findings";

  mkSkillCheck = item:
    pkgs.runCommand "skillspector-${item.safeName}" {} ''
      set -euo pipefail
      _work="$TMPDIR/work"
      mkdir -p "$_work"
      cp -rL ${item.src} "$_work/skill"
      chmod -R u+w "$_work/skill"
      if [[ -d "$_work/skill" && -f "$_work/skill/SKILL.md" ]]; then
        _status=0
        ${lib.getExe cfg.package} scan "$_work/skill" ${lib.escapeShellArgs baseFlags} --format json --output "$_work/report.json" > /dev/null 2>"$_work/stderr" || _status=$?
        if [[ $_status != 0 ]]; then
          printf 'SkillSpector: scanner exited %s for %q; build blocked (enable verboseReports for diagnostics)\n' "$_status" ${lib.escapeShellArg item.label} >&2
        fi
        _report_status=0
        ${lib.getExe pkgs.python3} ${./skillspector-report.py} "$_work/report.json" ${lib.escapeShellArg item.label} ${
        if cfg.failOnUnsafe
        then "1"
        else "0"
      } ${
        if cfg.verboseReports
        then "1"
        else "0"
      } ${cfg.reportThreshold} 2> "$out" || _report_status=$?
        if [[ $_report_status != 0 || $_status != 0 ]]; then
          cat "$out" >&2
          exit 1
        fi
      else
        : > "$out"
      fi
    '';

  skillChecks = map mkSkillCheck uniqueSkills;

  skillspectorReport = pkgs.runCommand "skillspector-report" {} ''
    mkdir -p "$out/share/skillspector"
    : > "$out/share/skillspector/report.txt"
    ${lib.concatMapStringsSep "\n" (check: "cat ${check} >> \"$out/share/skillspector/report.txt\"") skillChecks}
  '';
in {
  options.modules.ai.tools.skillspector = {
    enable = mkEnableOption "NVIDIA SkillSpector - security scanner for AI agent skills";

    package = mkOption {
      type = types.package;
      default = my-packages.skillspector;
      description = "The skillspector package to use";
    };

    scanOnActivation = mkOption {
      type = types.bool;
      default = true;
      description = "Scan generated Home Manager skills (cached per skill at Nix build time) before linking them into $HOME";
    };

    failOnUnsafe = mkOption {
      type = types.bool;
      default = true;
      description = "Abort Home Manager build/activation if SkillSpector recommendation is neither SAFE nor CAUTION";
    };

    failOnFindings = mkOption {
      type = types.bool;
      default = false;
      description = "Abort Home Manager build/activation if SkillSpector reports any active findings";
    };

    reportThreshold = mkOption {
      type = types.enum ["CAUTION" "DO_NOT_INSTALL"];
      default = "CAUTION";
      description = "Lowest skill recommendation to display; does not change activation blocking";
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
      ++ lib.optional cfg.scanOnActivation skillspectorReport;
  };
}
