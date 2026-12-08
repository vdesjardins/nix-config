{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  stdenv,
  chromium,
  google-chrome,
  pandoc,
  mermaid-cli,
  texliveSmall,
}: let
  browser =
    if stdenv.hostPlatform.isDarwin
    then google-chrome
    else chromium;
in
  buildNpmPackage {
    pname = "pi-markdown-preview";
    version = "0.29.2-unstable-2026-12-02";

    src = fetchFromGitHub {
      owner = "omaclaren";
      repo = "pi-markdown-preview";
      rev = "bc2d7d81e33bb79b37faad836c935650e2681275";
      hash = "sha256-BeUXSRrDZ8/n1GXdlwEEuXWulEMjIUQjg7WswxzKbFY=";
    };

    npmDepsFetcherVersion = 2;
    npmDepsHash = "sha256-dG3UfZbWT99hx7JHAe+R64vX89UdQCokvZxHWEneUVk=";
    packageLock = ./package-lock.json;
    postPatch = ''
      cp ${./package-lock.json} package-lock.json
    '';
    dontNpmBuild = true;

    propagatedBuildInputs = [
      browser
      pandoc
      mermaid-cli
      texliveSmall
    ];

    # Environment variables the pi module will inject into sessionVariables
    # so the extension can find Nix-managed runtime tools.
    passthru.piEnv = {
      PUPPETEER_EXECUTABLE_PATH = lib.getExe browser;
    };

    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r index.ts client shared package.json node_modules $out/
      runHook postInstall
    '';

    meta = with lib; {
      description = "Rendered markdown + LaTeX preview for pi, with terminal, browser, and PDF output";
      homepage = "https://github.com/omaclaren/pi-markdown-preview";
      license = licenses.mit;
    };
  }
