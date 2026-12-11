{
  config,
  lib,
  my-packages,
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
    ".copilot/skills"
    ".gemini/antigravity-cli/skills"
    ".kiro/skills"
    ".pi/agent/skills"
  ];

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

    failOnFindings = mkOption {
      type = types.bool;
      default = false;
      description = "Abort Home Manager activation if SkillSpector reports active findings";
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
          declare -A _skillspector_seen=()
          for _rel in ${lib.escapeShellArgs skillDirs}; do
            _dir="$newGenPath/home-files/$_rel"
            if [[ -d "$_dir" ]]; then
              _real="$(readlink -f "$_dir" || printf '%s' "$_dir")"
              if [[ -z "''${_skillspector_seen[$_real]:-}" ]]; then
                _skillspector_seen[$_real]=1
                noteEcho "Scanning skills in $_rel with SkillSpector..."
                ${lib.getExe cfg.package} scan "$_real" ${lib.escapeShellArgs scanFlags}
              fi
            fi
          done
        fi
      ''
    );
  };
}
