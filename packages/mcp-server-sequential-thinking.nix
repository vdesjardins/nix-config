{
  buildNpmPackage,
  fetchFromGitHub,
  typescript,
}:
buildNpmPackage rec {
  pname = "mcp-server-sequential-thinking";
  version = "172e0d52ae4add9ce7bbade3bfa842fce34157ce";

  src = fetchFromGitHub {
    owner = "modelcontextprotocol";
    repo = "servers";
    rev = version;
    hash = "sha256-dlzv0oUpbhUb/tv0fdPgaebfly3kX7gg8V/HLrV7obA=";
  };

  npmDepsHash = "sha256-F7+71UZFDHVhPnw4UN3LvXHoHDeGNMbyrOzYe1V8Jzc=";

  dontNpmPrune = true;

  postPatch = ''
    substituteInPlace tsconfig.json \
      --replace-fail '"resolveJsonModule": true' \
      '"resolveJsonModule": true, "types": ["node"]'
  '';

  npmWorkspace = "src/sequentialthinking";

  nativeBuildInputs = [
    typescript
  ];

  dontCheckForBrokenSymlinks = true;

  meta = {
    description = "Sequential Thinking MCP Server";
    homepage = "https://github.com/modelcontextprotocol/servers/tree/main/src/sequentialthinking";
    mainProgram = "mcp-server-sequential-thinking";
  };
}
