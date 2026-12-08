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
    rev = "e849e7cd19678b358ec1cd0465a74e122b6443c1";
    hash = "sha256-cqwLeXPUvDR/4HMYhJYJG0Ny4kpKKz8G7nJqIGUkPr4=";
  };
in
  python3Packages.buildPythonApplication {
    pname = "mcp-server-git";
    version = "2026.8.31-unstable-2026-12-05";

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
