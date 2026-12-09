{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.63.0-unstable-2026-12-08";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "70edebb38c51269395dc2b16969f7d57d51fb676";
    hash = "sha256-XfTTraBfDxyVtkyMGND9LSjnSmBbfhfuEbPVjiNHuZs=";
  };

  dontBuild = true;

  installPhase = ''
    mkdir -p $out
    cp index.ts package.json $out/
    cp -r lib $out/
  '';

  meta = with lib; {
    description = "Telegram runtime adapter for pi coding agent";
    homepage = "https://github.com/llblab/pi-telegram";
    license = licenses.mit;
  };
}
