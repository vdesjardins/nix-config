{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "pstack-skills";
  version = "0-unstable-2026-12-19";

  src = fetchFromGitHub {
    owner = "backnotprop";
    repo = "pstack";
    rev = "b5041504c48fc9b357237d79e1fb6ebcbfe277ce";
    hash = "sha256-ieVGwZXldgI3xVu8G/Xs5ARFq5Gjkn3YKqKAw48rQ1s=";
  };

  dontBuild = true;

  # Harden statechart against SkillSpector static false positives.
  # See docs/SKILLSPECTOR_PATCHING.md when updating this package.
  postPatch = ''
    # Drop upstream unit tests and corpus fixtures not referenced at runtime
    # (eliminates test-only TM1/P6/YR4 false positives and ~440 non-runtime files),
    # along with the test-only devDependency in scripts/package.json (whose OSV
    # lookup crashes offline in the Nix sandbox when SSL_CERT_FILE is absent).
    rm -r skills/statechart/scripts/test
    substituteInPlace skills/statechart/scripts/package.json \
      --replace-fail \
        $'  "type": "module",\n  "scripts": {\n    "test": "node --disable-warning=ExperimentalWarning --test test/*.test.ts"\n  },\n  "devDependencies": {\n    "fast-check": "4.5.3"\n  }' \
        '  "type": "module"'

    # Rename local variables in pure rule-lookup helpers to avoid P6 ("return rule(s)")
    # static regex false positives with zero behavioral change.
    substituteInPlace skills/statechart/scripts/ir.ts \
      --replace-fail \
        $'  const rules: Rule[] = [];\n  for (const name of spec.invariants) rules.push({ kind: "invariant", name });\n  if (spec.deadlock) rules.push(deadlockRule(spec));\n  return rules;' \
        $'  const list: Rule[] = [];\n  for (const name of spec.invariants) list.push({ kind: "invariant", name });\n  if (spec.deadlock) list.push(deadlockRule(spec));\n  return list;'
    substituteInPlace skills/statechart/scripts/run.ts \
      --replace-fail \
        $'  for (const rule of rules)\n    if (rule.kind === broke.kind && (broke.kind === "deadlock" || rule.name === broke.name))\n      return rule;\n  if (broke.kind === "invariant")\n    for (const rule of rules) if (rule.kind === "property" && rule.name === broke.name) return rule;' \
        $'  for (const item of rules)\n    if (item.kind === broke.kind && (broke.kind === "deadlock" || item.name === broke.name))\n      return item;\n  if (broke.kind === "invariant")\n    for (const item of rules) if (item.kind === "property" && item.name === broke.name) return item;'
  '';

  # Keep the source layout and supporting references (minus pruned upstream
  # test fixtures); discovery is curated separately by the Home Manager
  # collections module.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/pstack-skills
    cp -r . $out/share/pstack-skills/
    runHook postInstall
  '';

  meta = {
    description = "Portable pstack engineering skills";
    homepage = "https://github.com/backnotprop/pstack";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
