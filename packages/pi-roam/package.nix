{
  fetchurl,
  importNpmLock,
  lib,
  makeWrapper,
  nodejs_26,
  piSource,
  rustPlatform,
  stdenv,
}: let
  # WAITING(pi): drop this package once upstream's flake exports pi-roam.
  nodejs = nodejs_26;
  # Where src/daemons.ts looks. Only this system's daemon is built.
  daemonTarget = "linux-${
    if stdenv.hostPlatform.isAarch64
    then "arm64"
    else "x64"
  }";
  inherit (lib.importJSON (piSource + "/apps/roam/package.json")) version;
  catalogPin = lib.importJSON (piSource + "/nix/model-catalog.json");
  modelCatalog = fetchurl {
    name = "pi-model-catalog.json";
    url = "https://pi.dev/api/models/revisions/${catalogPin.revision}?types=chat,image,classifier";
    sha256 = lib.removePrefix "sha256-" catalogPin.revision;
  };
  # nodejs_26 and not the default: the hook rewrites the lock for this npm.
  npmDeps = importNpmLock {npmRoot = piSource;};

  daemon = rustPlatform.buildRustPackage {
    pname = "pi-env";
    inherit version;
    src = piSource;
    cargoRoot = "packages/env/daemon";
    buildAndTestSubdir = "packages/env/daemon";
    cargoLock.lockFile = piSource + "/packages/env/daemon/Cargo.lock";
    # nixpkgs asks aws-lc-sys for a system AWS-LC; build the vendored one.
    preBuild = "unset AWS_LC_SYS_USE_SYSTEM";
    doCheck = false;
  };
in
  stdenv.mkDerivation {
    pname = "pi-roam";
    inherit version npmDeps;
    src = piSource;

    npmRebuildFlags = ["--ignore-scripts"];
    nativeBuildInputs = [
      nodejs
      importNpmLock.npmConfigHook
      makeWrapper
    ];
    dontStrip = true;

    buildPhase = ''
      runHook preBuild
      node packages/ai/scripts/hydrate-model-catalog.ts ${modelCatalog}
      node --disable-warning=ExperimentalWarning ${./assemble.mjs} "$TMPDIR/release" ${piSource}/package-lock.json
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/pi-roam" "$out/bin"
      cp -R "$TMPDIR/release/install/node_modules" "$out/lib/pi-roam/"
      target="$out/lib/pi-roam/node_modules/@earendil-works/pi-env/bin/pi-env-${daemonTarget}"
      mkdir -p "$target"
      ln -s ${daemon}/bin/pi-env "$target/pi-env"
      makeWrapper ${lib.getExe nodejs} "$out/bin/pi-roam" \
        --add-flags "$out/lib/pi-roam/node_modules/@earendil-works/pi-roam/dist/pi-roam.js"
      runHook postInstall
    '';

    passthru = {inherit daemon;};
    meta = {
      description = "Self-hosted web interface for the Pi coding agent";
      homepage = "https://github.com/earendil-works/pi/tree/main/apps/roam";
      license = lib.licenses.mit;
      mainProgram = "pi-roam";
      platforms = ["x86_64-linux" "aarch64-linux"];
    };
  }
