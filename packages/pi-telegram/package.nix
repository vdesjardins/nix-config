{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-telegram";
  version = "0.74.0-unstable-2026-12-25";

  src = fetchFromGitHub {
    owner = "llblab";
    repo = "pi-telegram";
    rev = "7e0c95bfda6df652f1fa470ea5e1c884f4f3c383";
    hash = "sha256-ukhQyR2Dxtv5/hvXXVqpxrjHfdosNsSs2O/gAaQ8XPs=";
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
