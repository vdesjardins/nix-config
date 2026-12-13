{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "mcp-grafana";
  version = "2.8.0";

  src = fetchFromGitHub {
    owner = "grafana";
    repo = "mcp-grafana";
    tag = "v${version}";
    hash = "sha256-vv3cWHE9OdN0Fg/fEXto581ENvAcJF5OtgleRQ4MITk=";
  };

  vendorHash = "sha256-PMHiKyWWhh+woeLFIGACBZ0VvKkaxkwqtqWf3mC/CkQ=";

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
