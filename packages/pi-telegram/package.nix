{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.66.0-unstable-2026-12-16";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "afc6db60e8d5290d01f787e4ba45df357ab017a7";
    hash = "sha256-dw0xNtuFkG+HeE8hyethcfs2GNrCTAw/Sh4M1g8h284=";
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
