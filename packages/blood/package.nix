{
  autoPatchelfHook,
  fetchurl,
  lib,
  llvmPackages,
  makeWrapper,
  stdenv,
  versionCheckHook,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "blood";
  version = "0.0.28";

  src = fetchurl {
    url = "https://github.com/anomalyco/blood/releases/download/v${finalAttrs.version}/blood-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-ZyL0jsBAcBdZXAU5aCB3EyOFYHcQ8WV+N2aISmSDNls=";
  };

  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    zlib
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 blood "$out/bin/blood"
    mkdir -p "$out/share/blood"
    cp -r std-store "$out/share/blood/std-store"
    install -Dm644 LICENSE "$out/share/licenses/blood/LICENSE"
    install -Dm644 UNICODE-LICENSE.txt "$out/share/licenses/blood/UNICODE-LICENSE.txt"
    runHook postInstall
  '';

  postFixup = ''
    wrapProgram "$out/bin/blood" \
      --set-default BLOOD_STD_STORE "$out/share/blood/std-store" \
      --suffix PATH : ${lib.makeBinPath [llvmPackages.clang llvmPackages.lld]}
  '';

  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = {
    description = "Blood programming language compiler and sealed standard library";
    homepage = "https://github.com/anomalyco/blood";
    license = lib.licenses.mit;
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    platforms = ["x86_64-linux"];
    mainProgram = "blood";
  };
})
