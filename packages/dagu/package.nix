{
  lib,
  stdenv,
  fetchurl,
}: let
  version = "2.28.1";
  sources = {
    x86_64-linux = {
      url = "https://github.com/dagucloud/dagu/releases/download/v${version}/dagu_${version}_linux_amd64.tar.gz";
      hash = "sha256-9xOaQUSl9cFpHxSQCWSA/KirwM+LRYJ6wEq4k1pzZd4=";
    };
    aarch64-darwin = {
      url = "https://github.com/dagucloud/dagu/releases/download/v${version}/dagu_${version}_darwin_arm64.tar.gz";
      hash = lib.fakeHash;
    };
  };
  srcInfo = sources.${stdenv.hostPlatform.system} or (throw "Unsupported system: ${stdenv.hostPlatform.system}");
in
  stdenv.mkDerivation {
    pname = "dagu";
    inherit version;

    src = fetchurl {
      inherit (srcInfo) url hash;
    };

    sourceRoot = ".";
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 dagu $out/bin/dagu
      runHook postInstall
    '';

    meta = with lib; {
      description = "Lightweight cron-based DAG workflow engine";
      homepage = "https://github.com/dagucloud/dagu";
      license = licenses.gpl3Only;
      mainProgram = "dagu";
    };
  }
