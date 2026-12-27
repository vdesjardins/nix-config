{
  lib,
  fetchFromGitHub,
  fetchPypi,
  python313Packages,
}: let
  pywhatwgurl = python313Packages.buildPythonPackage rec {
    pname = "pywhatwgurl";
    version = "0.1.1";
    format = "wheel";

    src = fetchPypi {
      inherit pname version;
      format = "wheel";
      dist = "py3";
      python = "py3";
      hash = "sha256-1nBy0/cC+Jnm5d4HTn+hS1ycXIX2FsYBbE7vnJQRPV8=";
    };

    dependencies = with python313Packages; [idna];

    doCheck = false;
  };
in
  python313Packages.buildPythonApplication {
    pname = "skillspector";
    version = "2.14.0";
    pyproject = true;

    src = fetchFromGitHub {
      owner = "NVIDIA";
      repo = "SkillSpector";
      rev = "87229b3e73177bf1970d27915b3716ecb3d78eb9";
      hash = "sha256-p8hHi1iMF2J+FopCXt+eRvrhR9IZ2bzof+QD0hUo2jc=";
    };

    # Relax strict version pins that differ slightly from nixpkgs python313Packages
    pythonRelaxDeps = true;

    # WAITING(skillspector): The 2.14.0 source still declares 2.13.9 metadata.
    nativeBuildInputs = [python313Packages.pyprojectVersionPatchHook];

    build-system = with python313Packages; [hatchling];

    dependencies =
      (with python313Packages; [
        boto3
        click
        google-auth
        httpx
        langchain-anthropic
        langchain-aws
        langchain-core
        langchain-openai
        langgraph
        langsmith
        openai
        packaging
        pydantic
        pyyaml
        regex
        rich
        semver
        tree-sitter
        tree-sitter-bash
        tree-sitter-javascript
        tree-sitter-typescript
        typer
        yara-python
      ])
      ++ [pywhatwgurl];

    doCheck = false;

    meta = with lib; {
      description = "Security scanner for AI agent skills (NVIDIA SkillSpector)";
      homepage = "https://github.com/NVIDIA/SkillSpector";
      license = licenses.asl20;
      mainProgram = "skillspector";
      platforms = platforms.unix;
    };
  }
