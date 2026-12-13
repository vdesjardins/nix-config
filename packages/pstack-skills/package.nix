{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "pstack-skills";
  version = "0-unstable-2026-12-13";

  src = fetchFromGitHub {
    owner = "backnotprop";
    repo = "pstack";
    rev = "a1940ee2ebf6759bf801878b114f895d40dd0e50";
    hash = "sha256-DO/3jdBEtpo8GqNShYpDKHSycHVdxqjax0jxbnJokq4=";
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
