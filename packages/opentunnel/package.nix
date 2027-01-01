{
  fetchCrate,
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "opentunnel-cli";
  version = "0.7.0";

  src = fetchCrate {
    inherit (finalAttrs) pname version;
    hash = "sha256-60D5kvY1o02hq8WlrJS/KVhNOGktlr/mZ2xEgHw0FPo=";
  };
  cargoHash = "sha256-4dfiGQsQYRVHNqGFLHiw+aC1E3urlh1dQAByqPUeAH8=";

  # The published crate omits the workspace-level profile test vectors.
  checkFlags = ["--skip=config::tests::profile_vectors"];

  meta = {
    description = "OpenTunnel client for on-demand public HTTPS tunnels";
    homepage = "https://github.com/anomalyco/opentunnel";
    changelog = "https://github.com/anomalyco/opentunnel/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "opentunnel";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
})
