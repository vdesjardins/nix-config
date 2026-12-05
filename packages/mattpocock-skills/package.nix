{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "mattpocock-skills";
  version = "0-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "mattpocock";
    repo = "skills";
    rev = "f72828b1963140a33111a18bb3c4c64ebac305bc";
    hash = "sha256-tYJ765Nncko2rgfh5UR1+mOMZTC1VCZCXsMXNBxJTk4=";
  };

  dontBuild = true;

  # Keep the source layout and supporting references; discovery is curated
  # separately by the Home Manager collections module.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/mattpocock-skills
    cp -r . $out/share/mattpocock-skills/
    runHook postInstall
  '';

  meta = {
    description = "Matt Pocock's composable engineering skills";
    homepage = "https://github.com/mattpocock/skills";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
