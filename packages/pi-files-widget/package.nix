{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-files-widget";
  version = "usage-extension/v0.11.0-unstable-2026-12-21";

  src = fetchFromGitHub {
    owner = "tmustier";
    repo = "pi-extensions";
    rev = "e510814fdb992925809f501542d6697e83178bf7";
    hash = "sha256-eECEhL2Wa7sban5bVoR6N5sYaobSv8a3rYaOiFa2YJk=";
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
