{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.62.1-unstable-2026-12-03";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "d42882d243eae7270879f40ae44a60a20d7a0d14";
    hash = "sha256-QiocTuidV/3iOP1zGlkXN31XJT4gIodewm48yW1naxQ=";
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
