{
  fetchFromGitHub,
  python3,
  runCommand,
  stdenv,
}: let
  python = python3.withPackages (ps: [ps.pyyaml]);
in
  stdenv.mkDerivation (finalAttrs: {
    pname = "skill-creator";
    version = "0-unstable-2026-12-22";

    src = fetchFromGitHub {
      owner = "anthropics";
      repo = "skills";
      rev = "719bc4d770751e89b8937629f83a2f87bcdef070";
      sha256 = "sha256-xpSuQcB2C81rJ4PZmTVooP7ZImtxVAbYtRzOsiNC2/I=";
    };

    sourceRoot = "source/skills/skill-creator";

    dontBuild = true;

    nativeBuildInputs = [python];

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

    # Scripts import PyYAML and the prose invokes a bare `python`; pin both so the
    # skill does not rely on the agent's PATH. `claude` is left on PATH because
    # improve_description.py must call the user's authenticated agent CLI.
    installPhase = ''
      mkdir -p ${placeholder "out"}/skills/skill-creator
      cp -r . ${placeholder "out"}/skills/skill-creator/
      cd ${placeholder "out"}/skills/skill-creator
      chmod -R u+w .
      grep -rlE '^#!/usr/bin/env python3' --include='*.py' . | xargs chmod +x
      patchShebangs scripts eval-viewer
      sed -i -E 's#(^|[[:space:]])python (-m|<)#\1${python}/bin/python \2#' SKILL.md
      ! grep -nE '(^|[[:space:]])python (-m|<)' SKILL.md
    '';

    passthru.tests.pinned-tools = runCommand "skill-creator-pinned-tools" {} ''
      skill=${finalAttrs.finalPackage}/skills/skill-creator
      head -n1 $skill/scripts/quick_validate.py | grep -Eq '^#!/nix/store/.+/bin/python3$'
      ! grep -nE '(^|[[:space:]])python (-m|<)' $skill/SKILL.md
      # Empty environment: PyYAML and the interpreter must come from the store.
      env -i $skill/scripts/quick_validate.py $skill | grep -q 'Skill is valid'
      touch $out
    '';

    meta = {
      description = "Skill for creating new AI skills";
      license = "Apache-2.0";
    };
  })
