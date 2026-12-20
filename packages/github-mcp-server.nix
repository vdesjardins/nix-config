{
  lib,
  master,
  fetchFromGitHub,
  versionCheckHook,
}:
# Upstream requires Go 1.27.4; unstable still provides 1.27.3.
master.buildGo127Module rec {
  pname = "github-mcp-server";
  version = "2.4.1";

  src = fetchFromGitHub {
    owner = "github";
    repo = "github-mcp-server";
    rev = "v${version}";
    hash = "sha256-AxHCJ5JfZaD2qWCcBj5IkBCYEhLP8DijbRDEH4zZsWc=";
  };

  vendorHash = "sha256-a7sTFoezv3gCfZJAj6AFYHbiPxPsfdaE81HHZhs8tzI=";

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${version}"
    "-X main.commit=v${version}"
    "-X main.date=unknown"
  ];
  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = with lib; {
    description = "GitHub's official MCP Server";
    homepage = "https://github.com/github/github-mcp-server";
    license = licenses.mit;
    mainProgram = "github-mcp-server";
  };
}
