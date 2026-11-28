{
  lib,
  jq,
  stdenv,
  fetchurl,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "pi-open-code-review";
  version = "0.1.5";

  src = fetchurl {
    url = "https://registry.npmjs.org/pi-open-code-review/-/pi-open-code-review-${finalAttrs.version}.tgz";
    hash = "sha256-GOyY9aYSwthwBTd/2+Jsqixneq7JCq1PD0qIthrn3ro=";
  };

  nativeBuildInputs = [jq];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r extensions $out/
    # The open-code-review skill is already installed by the open-code-review module;
    # omit the bundled copy to avoid a duplicate skill collision in Pi.
    jq 'del(.pi.skills)' package.json > $out/package.json
    runHook postInstall
  '';

  meta = {
    description = "Pi coding agent extension and skill for Alibaba Open Code Review";
    homepage = "https://pi.dev/packages/pi-open-code-review";
    license = lib.licenses.asl20;
    platforms = lib.platforms.all;
  };
})
