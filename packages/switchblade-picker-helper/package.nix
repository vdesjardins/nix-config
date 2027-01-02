{
  cargo,
  lib,
  rustc,
  stdenv,
  versionCheckHook,
}:
stdenv.mkDerivation {
  pname = "switchblade-picker-helper";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./src
    ];
  };

  nativeBuildInputs = [
    cargo
    rustc
  ];

  buildPhase = ''
    runHook preBuild
    cargo build --release --offline
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    cargo test --offline
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 target/release/switchblade-picker-helper "$out/bin/switchblade-picker-helper"
    runHook postInstall
  '';

  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = {
    description = "Local loopback HTTP bridge for the generic Switchblade picker plugin";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "switchblade-picker-helper";
  };
}
