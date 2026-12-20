{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.71.0-unstable-2026-12-20";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "5899f33c22ac10f954be8f8542be53258bba72aa";
    hash = "sha256-us6KV8Tqr5wysPe2tsZWZidFxO+R8JLyvUKVbBTW++g=";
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
