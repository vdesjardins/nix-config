{
  callPackage,
  blood ? callPackage ../blood/package.nix {},
  fetchFromGitHub,
  lib,
  port ? 47391,
  stdenvNoCC,
}: let
  # Must match the Switchblade version packaged in packages/switchblade/package.nix.
  switchbladeSrc = fetchFromGitHub {
    owner = "anomalyco";
    repo = "switchblade";
    tag = "v0.1.39";
    hash = "sha256-uc63CrYwjLSL6KimbbrXzZv6oFOZyg5WYXuXy6Eqpf0=";
  };
in
  stdenvNoCC.mkDerivation {
    pname = "switchblade-picker-plugin";
    version = "0.1.0";

    dontUnpack = true;

    nativeBuildInputs = [blood];

    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME" "$TMPDIR/plugin"
      cp ${./package.blood} "$TMPDIR/plugin/package.blood"
      cp ${./plugin.blood} "$TMPDIR/plugin/plugin.blood"
      cat > "$TMPDIR/plugin/config.blood" <<'EOF'
      namespace picker

      priv const HELPER_URL: str = "http://127.0.0.1:${toString port}"
      EOF

      SB_ROOT="${switchbladeSrc}" \
        SB_BLOOD="${lib.getExe blood}" \
        blood run "${switchbladeSrc}/tools/build_plugin.blood" -- \
        "$TMPDIR/plugin" -o "$TMPDIR/plugin.wasm"
      runHook postBuild
    '';

    doCheck = true;
    checkPhase = ''
      runHook preCheck
      mkdir -p "$TMPDIR/test-ws/libs" "$TMPDIR/test-ws/guest"
      cp -r "${switchbladeSrc}/libs/plugin" "$TMPDIR/test-ws/libs/plugin"
      chmod -R u+w "$TMPDIR/test-ws/libs/plugin"
      cp "$TMPDIR/plugin/package.blood" "$TMPDIR/test-ws/guest/package.blood"
      cp "$TMPDIR/plugin/plugin.blood" "$TMPDIR/test-ws/guest/plugin.blood"
      cp "$TMPDIR/plugin/config.blood" "$TMPDIR/test-ws/guest/config.blood"
      cp ${./plugin_tests.blood} "$TMPDIR/test-ws/guest/plugin_tests.blood"
      cat > "$TMPDIR/test-ws/workspace.blood" <<'EOF'
      Workspace {
          members: ["libs/plugin", "guest"]
      }
      EOF
      (cd "$TMPDIR/test-ws" && blood --db "$TMPDIR/test-ws/.blood/store" test picker)
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall
      install -Dm644 "$TMPDIR/plugin.wasm" "$out/plugin.wasm"
      runHook postInstall
    '';

    passthru = {
      switchbladeVersion = "0.1.39";
    };

    meta = {
      description = "Generic Blood WebAssembly picker plugin for Switchblade";
      license = lib.licenses.mit;
      platforms = ["x86_64-linux"];
    };
  }
