{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "pstack-skills";
  version = "0-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "backnotprop";
    repo = "pstack";
    rev = "078ec1c5ded3cb9cf14923e2353443af352ba733";
    hash = "sha256-ZlUtq9EWIjAOflmAP3H0t4k8qGHb61ys2OorP/i7cBo=";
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
