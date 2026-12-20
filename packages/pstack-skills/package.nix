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

  # Keep the source layout and supporting references; discovery is curated
  # separately by the Home Manager collections module.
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
