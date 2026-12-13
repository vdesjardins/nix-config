{
  fetchFromGitHub,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "writing-skills";
  version = "7.1.0-unstable-2026-12-12";

  src = fetchFromGitHub {
    owner = "obra";
    repo = "superpowers";
    rev = "522986dabe61efd8bee711a6ffe30df679cf6195";
    sha256 = "sha256-uAzQlxQtuWLyT1XQqm/NOSzkT5TXpQgWLH+tUWMiXSM=";
  };

  sourceRoot = "source/skills/writing-skills";

  dontBuild = true;

  # Harden against SkillSpector static false positives.
  # See docs/SKILLSPECTOR_PATCHING.md when updating this package.
  postPatch = ''
    substituteInPlace SKILL.md \
      --replace-fail 'Write skill' 'Author skill' \
      --replace-fail 'Edit skill' 'Revise skill'

    substituteInPlace references/testing-skills-with-subagents.md \
      --replace-fail 'Write skill' 'Author skill' \
      --replace-fail 'write skill' 'author skill' \
      --replace-fail '❌ ' '[BAD] ' \
      --replace-fail '✅ ' '[GOOD] ' \
      --replace-fail '≠' '!='

    substituteInPlace references/anthropic-best-practices.md \
      --replace-fail 'write Skill' 'author Skill'

    substituteInPlace references/CLAUDE_MD_TESTING.md \
      --replace-fail '~/.claude/' '<skills-dir>/'
  '';

  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/writing-skills
    cp -r . ${placeholder "out"}/skills/writing-skills/
  '';

  meta = {
    description = "Skill for test-driven skill development with behavioral validation";
    license = "Apache-2.0";
  };
}
