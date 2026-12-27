{
  aws-lc,
  cacert,
  coreutils,
  fetchFromGitHub,
  gitMinimal,
  lib,
  openssh,
  pkg-config,
  rustPlatform,
  sqlite,
  stdenv,
  versionCheckHook,
  z3,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "openshell";
  version = "0.1.14";

  src = fetchFromGitHub {
    owner = "NVIDIA";
    repo = "OpenShell";
    tag = "v${finalAttrs.version}";
    hash = "sha256-a6xQKPAs708/WuQyYRyzNvgW4IIW1cNt/yZWAsj0k4U=";
  };

  cargoHash = "sha256-RlAOoAdIEQ5esB5CazZFu1uKgtoZBgkSva3akJfroy4=";

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
  ];

  buildInputs = [
    aws-lc
    sqlite
    # z3 5 replaced the sequence string solver with the incomplete nseq one, which
    # returns "unknown" for policy globs that the prover must decide.
    # WAITING(z3 > 5.5.0): Return to the nixpkgs z3 once the parity tests pass with it.
    ((z3.override {pythonBindings = false;}).overrideAttrs (_: {
      version = "4.13.4";
      src = fetchFromGitHub {
        owner = "Z3Prover";
        repo = "z3";
        tag = "z3-4.13.4";
        hash = "sha256-8hWXCr6IuNVKkOegEmWooo5jkdmln9nU7wI8T882BSE=";
      };
    }))
  ];

  nativeCheckInputs = [
    cacert
    gitMinimal
    openssh
  ];

  postPatch = ''
    substituteInPlace Cargo.toml \
      --replace-fail 'version = "0.0.0"' 'version = "${finalAttrs.version}"'
    substituteInPlace Cargo.toml \
      --replace-fail 'members = ["crates/*", "tests/policy-conformance"]' 'members = ["crates/openshell-cli"]'

    # Allow solver-backed parity tests more time under shared build load without
    # changing production timeouts or accepting inconclusive results.
    substituteInPlace crates/openshell-prover/tests/runtime_parity.rs \
      --replace-fail 'CheckOptions::new(Duration::from_secs(5))' 'CheckOptions::new(Duration::from_secs(60))'

    # Keep unit-test solver budgets consistent with parity tests under build load.
    substituteInPlace crates/openshell-prover/src/containment.rs \
      --replace-fail 'CheckOptions::new(Duration::from_secs(10))' 'CheckOptions::new(Duration::from_secs(60))'

    # Tests create shell scripts with FHS paths that do not exist in the Nix
    # build sandbox.
    substituteInPlace crates/openshell-core/src/e2fsprogs.rs \
      --replace-fail '#!/bin/sh' '#!${stdenv.shell}' \
      --replace-fail '/bin/sleep' '${lib.getExe' coreutils "sleep"}'
  '';

  env.OPENSHELL_IMAGE_TAG = finalAttrs.version;

  doCheck = !stdenv.hostPlatform.isDarwin;
  preCheck = ''
    export HOME="$TMPDIR"
  '';
  checkFlags = [
    # Timing-sensitive under the Nix build sandbox; all other e2fsprogs
    # preflight tests remain enabled.
    "--skip=e2fsprogs::tests::filesystem_preflight_bounds_each_output_stream"
    # The deferred OTLP collector times out in the build sandbox. Keep the
    # remaining telemetry tests enabled, including the TLS export tests.
    "--skip=export_starts_after_install_once_and_keeps_the_parent_trace"
  ];

  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = {
    description = "Safe, private runtime for autonomous AI agents";
    homepage = "https://github.com/NVIDIA/OpenShell";
    changelog = "https://github.com/NVIDIA/OpenShell/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "openshell";
    platforms = lib.platforms.all;
  };
})
