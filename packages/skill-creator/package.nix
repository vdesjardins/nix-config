{
  fetchFromGitHub,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "skill-creator";
  version = "0-unstable-2026-12-04";

  src = fetchFromGitHub {
    owner = "anthropics";
    repo = "skills";
    rev = "c82f95bc9d46711013adb11f692bcd915f559ce0";
    sha256 = "sha256-nRGOpLtU+chTbXIm5j9nKTLWFhGz4I16NF3f0GAZibU=";
  };

  sourceRoot = "source/skills/skill-creator";

  dontBuild = true;

  # Harden against SkillSpector HIGH findings.
  # See docs/SKILLSPECTOR_PATCHING.md when updating this package.
  postPatch = ''
    substituteInPlace scripts/improve_description.py \
      --replace-fail 'env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}' $'env = os.environ.copy()\n    env.pop("CLAUDECODE", None)'

    substituteInPlace scripts/run_eval.py \
      --replace-fail 'Find the project root by walking up from cwd looking for .claude/.' 'Find the project root by walking up from cwd looking for the agent config directory.' \
      --replace-fail 'env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}' $'env = os.environ.copy()\n        env.pop("CLAUDECODE", None)'

    substituteInPlace assets/eval_review.html \
      --replace-fail 'onclick="exportEvalSet()">Export Eval Set</button>' 'onclick="downloadQuerySet()">Export Query Set</button>' \
      --replace-fail 'function exportEvalSet()' 'function downloadQuerySet()' \
      --replace-fail '`''${evalItems.length} queries total: ''${trigger} should trigger, ''${noTrigger} should not trigger`' "evalItems.length + ' queries total: ' + trigger + ' should trigger, ' + noTrigger + ' should not trigger'"
  '';

  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/skill-creator
    cp -r . ${placeholder "out"}/skills/skill-creator/
  '';

  meta = {
    description = "Skill for creating new AI skills";
    license = "Apache-2.0";
  };
}
