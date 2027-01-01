{
  flake,
  pkgs,
  ...
}: let
  dagu = flake.packages.${pkgs.stdenv.hostPlatform.system}.dagu;

  image = pkgs.dockerTools.buildImage {
    name = "dagu-smoke";
    tag = "1";
    copyToRoot = [
      pkgs.pkgsStatic.busybox
      (pkgs.writeTextDir "image-marker" "dagu-smoke-image\n")
    ];
  };

  # grep exits non-zero on the host, which has neither the marker nor gVisor.
  dag = pkgs.writeText "smoke.yaml" ''
    steps:
      - id: smoke
        sandbox: { image: "localhost:5000/dagu-smoke:1" }
        run: grep -x dagu-smoke-image /image-marker && uname -r | grep gvisor
  '';
in {
  # The release has no source hash for other systems.
  systems = ["x86_64-linux"];

  # A changed helper no longer matches the digest pinned in dagu.
  checks.layout = pkgs.runCommand "dagu-installed-layout" {} ''
    mkdir release
    tar xzf ${dagu.src} -C release
    diff -r release/dagu-sandbox ${dagu}/lib/dagu/dagu-sandbox
    cmp release/dagu ${dagu}/lib/dagu/dagu
    test "$(readlink -f ${dagu}/bin/dagu)" = ${dagu}/lib/dagu/dagu
    touch $out
  '';

  checks.sandbox = pkgs.testers.runNixOSTest {
    name = "dagu-sandbox";
    nodes.machine = {
      services.dockerRegistry.enable = true;
      environment.systemPackages = [dagu pkgs.skopeo];
      users.users.runner.isNormalUser = true;
      virtualisation.memorySize = 2048;
    };
    testScript = ''
      machine.wait_for_unit("docker-registry.service")
      machine.wait_for_open_port(5000)
      machine.succeed(
          "skopeo copy --insecure-policy --dest-tls-verify=false"
          " docker-archive:${image} docker://localhost:5000/dagu-smoke:1"
      )
      machine.succeed("su runner -c 'dagu sandbox check'")
      machine.succeed("su - runner -c 'dagu start ${dag}'")
    '';
  };
}
