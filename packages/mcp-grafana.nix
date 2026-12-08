{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "mcp-grafana";
  version = "2.5.0";

  src = fetchFromGitHub {
    owner = "grafana";
    repo = "mcp-grafana";
    tag = "v${version}";
    hash = "sha256-A53KFWeTXJJ9MW8reiF95mbhOsbDeQXWE5YYKGb8nm0=";
  };

  vendorHash = "sha256-qNMrfErsixSU0Hc1k+m25jaLffwg09nfmZx9VY8ypH8=";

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
