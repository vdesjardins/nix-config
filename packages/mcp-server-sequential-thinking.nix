{
  buildNpmPackage,
  fetchFromGitHub,
  typescript,
}:
buildNpmPackage {
  pname = "mcp-server-sequential-thinking";
  version = "2.9.0-unstable-2026-12-18";

  src = fetchFromGitHub {
    owner = "modelcontextprotocol";
    repo = "servers";
    rev = "27190e142ff46b7795382ebdb54bff916d751726";
    hash = "sha256-3P4WN6PTG/rRmLlijoP5uvgKIy6mJ2NYBnIuRxGJkp8=";
  };

  npmDepsHash = "sha256-+pOyNx6WNRvWxHgvAB7yRByKKTXc+ie51Kfd2S8Eo8A=";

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
