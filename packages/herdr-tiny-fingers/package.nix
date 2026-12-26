{
  fetchFromGitHub,
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "herdr-tiny-fingers";
  version = "0.1.0-unstable-2026-10-23";

  # The plugin reads pane contents: review the diff before bumping.
  src = fetchFromGitHub {
    owner = "hotchpotch";
    repo = "herdr-tiny-fingers";
    rev = "3107e5d3547ab23b064f13576508bbd68186cf57";
    hash = "sha256-q+ZE7KyHw+8KhOyxxYWGxSno2vlluiHfU/uur5Db+iQ=";
  };

  cargoHash = "sha256-bGsLgaeD/8m/OhFp4NfrwgdZFtyJna67eB2XSWyHwyU=";

  # The layout `herdr plugin link` expects: the manifest names target/release.
  postInstall = ''
    plugin=$out/share/herdr/plugins/herdr-tiny-fingers
    mkdir -p "$plugin/target/release"
    cp herdr-plugin.toml "$plugin/"
    ln -s "$out/bin/herdr-tiny-fingers" "$plugin/target/release/"
  '';

  meta = {
    description = "tmux-fingers style copy hints for Herdr";
    homepage = "https://github.com/hotchpotch/herdr-tiny-fingers";
    license = lib.licenses.mit;
    mainProgram = "herdr-tiny-fingers";
    platforms = lib.platforms.unix;
  };
}
