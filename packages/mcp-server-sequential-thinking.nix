{
  buildNpmPackage,
  fetchFromGitHub,
  typescript,
}:
buildNpmPackage {
  pname = "mcp-server-sequential-thinking";
  version = "2.10.0-unstable-2026-12-25";

  src = fetchFromGitHub {
    owner = "modelcontextprotocol";
    repo = "servers";
    rev = "aeb33c4a7f9761f1428760579209344cbb7cb997";
    hash = "sha256-xdsJ3ZchcHDJv9+Cv0s1zWLU00VgXtIPndLUzSJzZTI=";
  };

  npmDepsHash = "sha256-Nqr7/sal9c1CJJ12Ir7pEsFloSHFmMDqEGnr54Z++EQ=";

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
