{
  lib,
  stdenv,
  fetchurl,
}: let
  version = "2.32.1";
  sources = {
    x86_64-linux = {
      url = "https://github.com/dagucloud/dagu/releases/download/v${version}/dagu_${version}_linux_amd64.tar.gz";
      hash = "sha256-Izvo2WXsSxtYAi+x1UM9jgUFbIS+z6XVWnWlSoT/LoU=";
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
    # Dagu verifies each sandbox helper against a digest pinned in its binary.
    dontStrip = true;
    dontPatchELF = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 dagu $out/lib/dagu/dagu
      # Dagu looks for the helpers beside its resolved executable.
      cp -r dagu-sandbox $out/lib/dagu/dagu-sandbox
      mkdir -p $out/bin
      ln -s ../lib/dagu/dagu $out/bin/dagu
      runHook postInstall
    '';

    meta = with lib; {
      description = "Lightweight cron-based DAG workflow engine";
      homepage = "https://github.com/dagucloud/dagu";
      license = licenses.gpl3Only;
      mainProgram = "dagu";
    };
  }
