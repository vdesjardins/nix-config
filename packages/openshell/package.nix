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
  version = "0.1.12";

  src = fetchFromGitHub {
    owner = "NVIDIA";
    repo = "OpenShell";
    tag = "v${finalAttrs.version}";
    hash = "sha256-60jQVGYOa7CeOIbO9hTiN9cx4wB09ANyk9GFYdu+LRQ=";
  };

  cargoHash = "sha256-01vY67xrLbjYOLI6dyQftWo9Lk5Ve7gXqrvJhF+aLw8=";

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
  ];

  buildInputs = [
    aws-lc
    sqlite
    z3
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
