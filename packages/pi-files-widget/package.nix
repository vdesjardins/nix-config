{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-files-widget";
  version = "usage-extension/v0.10.2-unstable-2026-11-27";

  src = fetchFromGitHub {
    owner = "tmustier";
    repo = "pi-extensions";
    rev = "befb7e9b081aa9a2e4a0dc1f0bdcfdb423ba5006";
    hash = "sha256-z29KlMxCKtF27OcpH8pdThMor7nktOVc+Qh1bFh/IwQ=";
  };

  sourceRoot = "source/files-widget";

  dontBuild = true;

  installPhase = ''
    mkdir -p $out
    cp -r *.ts package.json $out/
  '';

  meta = with lib; {
    description = "In-terminal file browser and viewer for Pi";
    homepage = "https://github.com/tmustier/pi-extensions/tree/main/files-widget";
    license = licenses.mit;
  };
}
