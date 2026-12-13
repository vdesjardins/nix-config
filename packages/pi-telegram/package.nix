{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.64.0-unstable-2026-12-12";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "2558d6b8efb8ef8fbdbf26cddbbf83f4e7ddf955";
    hash = "sha256-6oflgRcrCA9oOCzaBU6HkK88nkn+SLTYPAkOuuqCXDI=";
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
