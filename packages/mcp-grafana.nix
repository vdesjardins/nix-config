{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "mcp-grafana";
  version = "2.10.0";

  src = fetchFromGitHub {
    owner = "grafana";
    repo = "mcp-grafana";
    tag = "v${version}";
    hash = "sha256-KDYfqG7dFcqzA31qhgITFVAzbf86o/xHom36Owevgls=";
  };

  vendorHash = "sha256-WPzMjn3vJtvfr6JcG0Sfn4tdltX9TtO4k4K0GjOdcys=";

  # WAITING(go >= 1.27.5): drop this patch; the pinned toolchain trails upstream's go directive.
  postPatch = ''
    substituteInPlace go.mod --replace-fail 'go 1.27.5' 'go 1.27.4'
  '';

  subPackages = ["cmd/mcp-grafana"];

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "MCP server for Grafana";
    homepage = "https://github.com/grafana/mcp-grafana";
    changelog = "https://github.com/grafana/mcp-grafana/releases/tag/v${version}";
    license = lib.licenses.asl20;
    mainProgram = "mcp-grafana";
  };
}
