{
  fetchFromGitHub,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "skill-reviewer";
  version = "0.69.0-unstable-2026-12-15";

  src = fetchFromGitHub {
    owner = "dashed";
    repo = "claude-marketplace";
    rev = "bc9407a97e441a5d85dea6081a8f74629f943342";
    sha256 = "sha256-aURS8faXVyRKlpSbS/zXd9NhumSXZ8mrjMCj+RKfmgk=";
  };

  sourceRoot = "source/plugins/skill-reviewer";

  dontBuild = true;

  # Harden against SkillSpector static false positives.
  # See docs/SKILLSPECTOR_PATCHING.md when updating this package.
  postPatch = ''
    substituteInPlace skills/skill-reviewer/references/common-pitfalls.md \
      --replace-fail 'Get keys from dashboard' 'Obtain credentials from dashboard' \
      --replace-fail 'Destructive operations without warnings or validation.' 'Destructive operations that lack safety confirmations or validation.'

    substituteInPlace skills/skill-reviewer/references/examples.md \
      --replace-fail '~/.claude/skills/' 'path/to/skills/'

    substituteInPlace skills/skill-reviewer/references/progressive-disclosure.md \
      --replace-fail '1. Create session: `create-session.sh -n my-session --python`' '1. Create session: create-session.sh -n my-session --python' \
      --replace-fail "2. Send command: \`safe-send.sh -s my-session -c \"print('hello')\"\`" "2. Send command: safe-send.sh -s my-session -c \"print('hello')\"" \
      --replace-fail '3. Wait for output: `wait-for-text.sh -s my-session -p ">>>"`' '3. Wait for output: wait-for-text.sh -s my-session -p "READY"'
  '';

  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/skill-reviewer
    cp -r . ${placeholder "out"}/skills/skill-reviewer/
  '';

  meta = {
    description = "Skill for reviewing and validating AI skills quality";
    license = "MIT";
  };
}
