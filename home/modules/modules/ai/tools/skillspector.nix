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

  # home.file is Home Manager's explicit installation interface. Trust only
  # sources declared for skill targets, not arbitrary store paths or HOME.
  skillSources = map (file: toString (config.lib.file.sourceStorePath file)) (lib.filter
    (file:
      file.enable
      && lib.any (dir:
        file.target == dir || lib.hasPrefix "${dir}/" file.target)
      skillDirs)
    (builtins.attrValues config.home.file));
  sourceManifest = pkgs.writeText "skillspector-sources.json" (builtins.toJSON skillSources);

  scanFlags =
    ["--recursive"]
    ++ cfg.extraArgs
    ++ lib.optional cfg.failOnFindings "--fail-on-findings";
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
      description = "Scan generated Home Manager skill directories before linking them into $HOME";
    };

    failOnUnsafe = mkOption {
      type = types.bool;
      default = true;
      description = "Abort Home Manager activation if SkillSpector recommendation is neither SAFE nor CAUTION";
    };

    failOnFindings = mkOption {
      type = types.bool;
      default = false;
      description = "Abort Home Manager activation if SkillSpector reports any active findings";
    };

    extraArgs = mkOption {
      type = types.listOf types.str;
      default = ["--no-llm"];
      description = "Extra arguments passed to skillspector scan during activation";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    home.activation.skillspectorScan = mkIf cfg.scanOnActivation (
      lib.hm.dag.entryBefore ["linkGeneration"] ''
        if [[ -n "''${newGenPath:-}" && -d "$newGenPath/home-files" ]]; then
          _skillspector_files="$(readlink -f "$newGenPath/home-files")" || exit 1
          declare -A _skillspector_seen=()
          for _rel in ${lib.escapeShellArgs skillDirs}; do
            _dir="$newGenPath/home-files/$_rel"
            if [[ -e "$_dir" || -L "$_dir" ]]; then
              _real="$(readlink -f "$_dir" || printf '%s' "$_dir")"
              if [[ -z "''${_skillspector_seen[$_real]:-}" ]]; then
                _skillspector_seen[$_real]=1
                noteEcho "Scanning skills in $_rel with SkillSpector..."
                # Subshell owns staging/report lifetime, including failed scans.
                (
                  _tmpdir="$(mktemp -d)" || exit 1
                  trap 'rm -rf -- "$_tmpdir"' EXIT
                  trap 'exit 130' INT
                  trap 'exit 143' HUP TERM
                  ${lib.getExe pkgs.python3} ${./skillspector-stage.py} "$_dir" "$_tmpdir/skills" ${sourceManifest} "$_skillspector_files/$_rel" || exit 1
                  _report="$_tmpdir/report.json"
                  ${lib.getExe cfg.package} scan "$_tmpdir/skills" ${lib.escapeShellArgs scanFlags} --format json --output "$_report" || exit 1
                  _rec="$(${lib.getExe pkgs.jq} -er '.risk_recommendation // .risk_assessment.recommendation // "UNKNOWN"' "$_report")" || exit 1
                  noteEcho "SkillSpector recommendation for $_rel: $_rec"
                  ${lib.optionalString cfg.failOnUnsafe ''
          if [[ "$_rec" != "SAFE" && "$_rec" != "CAUTION" ]]; then
            errorEcho "SkillSpector blocked activation for $_rel (recommendation: $_rec)"
            exit 1
          fi
        ''}
                ) || exit 1
              fi
            fi
          done
        fi
      ''
    );
  };
}
