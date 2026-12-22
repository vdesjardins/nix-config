{
  lib,
  python3,
  stdenvNoCC,
}: let
  addonId = "desktop-session-restore@vdesjardins.github.io";
  inherit (lib.importJSON ./src/manifest.json) version;
  # Release Firefox only loads add-ons signed by Mozilla; see README.md.
  signedXpi = ./signed + "/${version}.xpi";
  isSigned = builtins.pathExists signedXpi;
in
  stdenvNoCC.mkDerivation {
    pname = "desktop-session-restore-firefox-extension";
    inherit version;

    src = ./src;

    nativeBuildInputs = [python3];

    dontConfigure = true;

    buildPhase = ''
      runHook preBuild
      ${
        if isSigned
        then "cp ${signedXpi} extension.xpi"
        else "python3 ${./zip.py} . extension.xpi"
      }
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm644 extension.xpi \
        "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/${addonId}.xpi"
      runHook postInstall
    '';

    passthru = {inherit addonId isSigned;};

    meta = {
      description = "Firefox window identity extension for desktop-session-restore";
      license = lib.licenses.mit;
      platforms = lib.platforms.linux;
    };
  }
