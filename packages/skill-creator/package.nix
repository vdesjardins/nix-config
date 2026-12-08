{
  fetchFromGitHub,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "skill-creator";
  version = "0-unstable-2026-12-04";

  src = fetchFromGitHub {
    owner = "anthropics";
    repo = "skills";
    rev = "c82f95bc9d46711013adb11f692bcd915f559ce0";
    sha256 = "sha256-nRGOpLtU+chTbXIm5j9nKTLWFhGz4I16NF3f0GAZibU=";
  };

  sourceRoot = "source/skills/skill-creator";

  dontBuild = true;

  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/skill-creator
    cp -r . ${placeholder "out"}/skills/skill-creator/
  '';

  meta = {
    description = "Skill for creating new AI skills";
    license = "Apache-2.0";
  };
}
