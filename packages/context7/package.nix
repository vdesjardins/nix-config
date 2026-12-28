{
  lib,
  buildNpmPackage,
  fetchurl,
  jq,
}:
buildNpmPackage rec {
  pname = "context7";
  version = "4.9.20";

  # Upstream now releases from a pnpm monorepo. The npm archive includes
  # the compiled MCP server, without requiring the workspace build tooling.
  src = fetchurl {
    url = "https://registry.npmjs.org/@upstash/context7-mcp/-/context7-mcp-${version}.tgz";
    hash = "sha256-8c/wjR7/F80s35n0FEWndEDwpTIcuIGTxwOyq4R9XVo=";
  };

  npmDepsHash = "sha256-hAv1pFiOTxX4PZddaoEQk1oS5C6eA6/L/rMaERmNv04=";
  dontNpmBuild = true;

  packageLock = ./package-lock.json;

  postPatch = ''
    ${lib.getExe jq} 'del(.devDependencies, .scripts)' package.json > package.json.tmp
    mv package.json.tmp package.json
    cp ${./package-lock.json} ./package-lock.json
  '';

  meta = with lib; {
    description = "Context7 MCP Server -- Up-to-date code documentation for LLMs and AI code editors ";
    homepage = "https://github.com/upstash/context7";
    license = licenses.mit;
    mainProgram = "context7-mcp";
  };
}
