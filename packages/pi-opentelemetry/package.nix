{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:
buildNpmPackage rec {
  pname = "pi-opentelemetry";
  version = "0.1.3";

  src = fetchFromGitHub {
    owner = "devkade";
    repo = "pi-opentelemetry";
    tag = "v${version}";
    hash = "sha256-DqPreN62a0gnJwZMRwNj0iyZuXlGGbbY7z8lhC5D/3A=";
  };

  npmDepsFetcherVersion = 2;
  npmDepsHash = "sha256-QoAHKndmnHKogiqeLKPTpayVgcZxoJDx6ImdCJzki9U=";
  dontNpmBuild = true;

  passthru.piEnv = {
    PI_OTEL_ENABLE = "1";
    OTEL_TRACES_EXPORTER = "otlp";
    OTEL_EXPORTER_OTLP_TRACES_ENDPOINT = "http://127.0.0.1:4318/v1/traces";
    OTEL_PRIVACY_PROFILE = "strict";
    OTEL_METRICS_EXPORTER = "otlp";
    OTEL_EXPORTER_OTLP_METRICS_ENDPOINT = "http://127.0.0.1:4318/v1/metrics";
  };

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r src package.json node_modules $out/
    runHook postInstall
  '';

  meta = with lib; {
    description = "OpenTelemetry tracing and metrics extension for pi";
    homepage = "https://github.com/devkade/pi-opentelemetry";
    license = licenses.mit;
  };
}
