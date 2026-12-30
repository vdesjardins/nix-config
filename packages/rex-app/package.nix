{
  _7zz,
  fetchurl,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "rex-app";
  # Also the newest build on the preview channel; bump by hand from
  # https://formulae.brew.sh/cask/rex-app
  version = "1.0.2";
  build = "2522";

  src = fetchurl {
    url = "https://blob.superlogical.com/public/rex-app/stable-arm64/Rex-${finalAttrs.version}-${finalAttrs.build}.dmg";
    hash = "sha256-zwgoOQORv2MeWzYkrB+Oejk2p0EWSqjVutqROpzsNtQ=";
  };

  nativeBuildInputs = [_7zz];

  # -snld keeps the framework symlinks, which the code signature covers.
  unpackPhase = ''
    runHook preUnpack
    7zz x -snld "$src"
    runHook postUnpack
  '';
  sourceRoot = "Rex";

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Applications"
    cp -R Rex.app "$out/Applications/"
    runHook postInstall
  '';

  # Any change to the bundle breaks its notarized signature.
  dontFixup = true;

  meta = {
    description = "Native macOS app for the Rex terminal multiplexer";
    homepage = "https://superlogical.com/rex";
    license = lib.licenses.unfree;
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    platforms = ["aarch64-darwin"];
  };
})
