{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "pstack-skills";
  version = "0-unstable-2026-12-08";

  src = fetchFromGitHub {
    owner = "backnotprop";
    repo = "pstack";
    rev = "16c0dd4f8ba0b3a56e73216298948df6950f2d55";
    hash = "sha256-5uRbkX4qJ+I1gruUCcsTYpYST9O64/nj+ZO2m85Vn+A=";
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
