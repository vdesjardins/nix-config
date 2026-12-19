{
  fetchFromGitHub,
  graphviz,
  nodejs,
  runCommand,
  stdenv,
}:
stdenv.mkDerivation (finalAttrs: {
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

  nativeBuildInputs = [nodejs];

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

  # render-graphs.js shells out to graphviz `dot` and the docs call a bare
  # `node`; pin both so the skill does not rely on the agent's PATH.
  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/writing-skills
    cp -r . ${placeholder "out"}/skills/writing-skills/
    cd ${placeholder "out"}/skills/writing-skills
    chmod -R u+w .
    chmod +x render-graphs.js
    substituteInPlace render-graphs.js \
      --replace-fail "execFileSync('dot', ['-Tsvg']" "execFileSync('${graphviz}/bin/dot', ['-Tsvg']" \
      --replace-fail "execFileSync('dot', ['-V']" "execFileSync('${graphviz}/bin/dot', ['-V']"
    patchShebangs render-graphs.js
    substituteInPlace references/flowcharts.md \
      --replace-fail 'node ./render-graphs.js' '${nodejs}/bin/node ./render-graphs.js'
  '';

  passthru.tests.pinned-tools = runCommand "writing-skills-pinned-tools" {} ''
    skill=${finalAttrs.finalPackage}/skills/writing-skills
    head -n1 $skill/render-graphs.js | grep -Eq '^#!/nix/store/.+/bin/node$'
    grep -q "execFileSync('/nix/store/.*/bin/dot'" $skill/render-graphs.js
    ! grep -q "execFileSync('dot'" $skill/render-graphs.js
    ! grep -nE '(^|[[:space:]])node \./render-graphs' $skill/references/flowcharts.md
    # Empty environment: node and dot must come from the store.
    mkdir -p $TMPDIR/fixture
    printf '# T\n\n```dot\ndigraph g {\n  a -> b;\n}\n```\n' > $TMPDIR/fixture/SKILL.md
    cp -r $skill $TMPDIR/skill && chmod -R u+w $TMPDIR/skill
    cd $TMPDIR/skill
    env -i ./render-graphs.js $TMPDIR/fixture | grep -q 'Rendered: g.svg'
    touch $out
  '';

  meta = {
    description = "Skill for test-driven skill development with behavioral validation";
    license = "Apache-2.0";
  };
})
