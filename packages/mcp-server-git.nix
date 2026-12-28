{
  python3Packages,
  fetchFromGitHub,
}: let
  # WAITING(nixpkgs): remove the SDK override when mcp >= 2.4 is available (nix-107t).
  mcp =
    (python3Packages.mcp.override {
      mcp-types = python3Packages.mcp-types.overridePythonAttrs {
        inherit (mcp) version src;
      };
    }).overridePythonAttrs (old: {
      nativeCheckInputs = old.nativeCheckInputs ++ [python3Packages.pillow];
      # Like nixpkgs' existing stdio exclusions, these children discard PYTHONPATH.
      disabledTests =
        old.disabledTests
        ++ [
          "test_a_tool_result_spanning_many_pipe_reads_reaches_the_client_intact"
          "test_a_2026_client_answers_questions_and_listens_for_changes_over_stdio"
          "test_a_differently_cased_name_is_a_separate_variable_on_posix"
        ];
      version = "2.4.0";
      src = fetchFromGitHub {
        owner = "modelcontextprotocol";
        repo = "python-sdk";
        tag = "v2.4.0";
        hash = "sha256-cFXJ+3ayyREDuqzaeF12Xz9wR678sVAUxTZpMeleO7Y=";
      };
    });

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
    rev = "aeb33c4a7f9761f1428760579209344cbb7cb997";
    hash = "sha256-xdsJ3ZchcHDJv9+Cv0s1zWLU00VgXtIPndLUzSJzZTI=";
  };
in
  python3Packages.buildPythonApplication {
    pname = "mcp-server-git";
    version = "2.10.0-unstable-2026-12-25";

    inherit src;

    propagatedBuildInputs =
      [gitpython mcp]
      ++ (with python3Packages; [
        uv
        hatchling
        click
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
