{stdenv}:
stdenv.mkDerivation {
  pname = "skill-land-it";
  version = "0.1.0";

  src = ./.;

  dontBuild = true;

  installPhase = ''
    mkdir -p $out/skills/land-it
    cp SKILL.md $out/skills/land-it/
  '';
}
