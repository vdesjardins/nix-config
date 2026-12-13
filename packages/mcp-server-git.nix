{
  python3Packages,
  fetchFromGitHub,
}: let
  # The current server requires GitPython >= 3.1.60, newer than nixpkgs.
  gitpython = python3Packages.gitpython.overridePythonAttrs {
    version = "3.2.0";
    src = fetchFromGitHub {
      owner = "gitpython-developers";
      repo = "GitPython";
      tag = "3.2.0";
      hash = "sha256-7y0733illPou3wL6mHlNCWKfLe72nXYU+BGDcYKH6jw=";
    };
  };

  src = fetchFromGitHub {
    owner = "modelcontextprotocol";
    repo = "servers";
    rev = "172e0d52ae4add9ce7bbade3bfa842fce34157ce";
    hash = "sha256-dlzv0oUpbhUb/tv0fdPgaebfly3kX7gg8V/HLrV7obA=";
  };
in
  python3Packages.buildPythonApplication {
    pname = "mcp-server-git";
    version = "2.8.0-unstable-2026-12-11";

    inherit src;

    propagatedBuildInputs =
      [gitpython]
      ++ (with python3Packages; [
        uv
        hatchling
        click
        mcp
        pydantic
      ]);

    pyproject = true;

    sourceRoot = "${src.name}/src/git";

    meta = {
      description = "Git MCP Server";
      homepage = "https://github.com/modelcontextprotocol/servers/tree/main/src/git";
      mainProgram = "mcp-server-git";
    };
  }
