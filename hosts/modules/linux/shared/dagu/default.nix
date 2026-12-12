{
  config,
  inputs,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;
  daguDir = "/var/lib/dagu";
  daguEnvFile = "${daguDir}/env";
  daguPort = 8091;
  daguPkg = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.dagu;
  piPkg = inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.pi;
  piOtelPkg = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pi-opentelemetry;
in {
  environment.systemPackages = with pkgs; [
    daguPkg
    gh
    git
    nushell
    piPkg
  ];

  system.activationScripts.dagu-secrets.text =
    # bash
    ''
      export HOME=/root

      mkdir -p ${daguDir}/dags
      chown -R admin:users ${daguDir}
      chmod 750 ${daguDir}

      rm -f ${daguDir}/dags/*.yaml
      for f in ${./dags}/*.yaml; do
        [ -f "$f" ] || continue
        install -m 644 -o admin -g users "$f" "${daguDir}/dags/$(basename "$f")"
      done
      ln -sfn ${piOtelPkg} ${daguDir}/pi-opentelemetry

      DISCORD_WEBHOOK="$(${pkgs.passage}/bin/passage hosts/${hostName}/dagu/discord-webhook 2>/dev/null || true)"
      GITHUB_PAT="$(${pkgs.passage}/bin/passage hosts/${hostName}/dagu/nix-update/github-token 2>/dev/null || true)"

      cat << EOF > ${daguEnvFile}
      DISCORD_WEBHOOK=$DISCORD_WEBHOOK
      GH_TOKEN=$GITHUB_PAT
      EOF
      chown admin:users ${daguEnvFile}
      chmod 600 ${daguEnvFile}
    '';

  systemd.services.dagu = {
    description = "Dagu workflow engine";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];

    environment = {
      DAGU_HOME = daguDir;
      DAGU_DAGS = "${daguDir}/dags";
      DAGU_HOST = "127.0.0.1";
      DAGU_PORT = toString daguPort;
      DAGU_PUBLIC_URL = "https://dagu.kube-stack.org";
      DAGU_SERVER_METRICS = "public";
      DAGU_TZ = "America/Toronto";
      PYTHONUNBUFFERED = "1";
      PI_OTEL_ENABLE = "1";
      OTEL_TRACES_EXPORTER = "otlp";
      OTEL_EXPORTER_OTLP_TRACES_ENDPOINT = "http://127.0.0.1:4318/v1/traces";
      OTEL_PRIVACY_PROFILE = "strict";
      OTEL_METRICS_EXPORTER = "otlp";
      OTEL_EXPORTER_OTLP_METRICS_ENDPOINT = "http://127.0.0.1:4318/v1/metrics";
      PI_OTEL_EXTENSION = "${piOtelPkg}/src/index.ts";
    };

    path = with pkgs; [
      bash
      coreutils
      curl
      daguPkg
      dolt
      gh
      git
      gnugrep
      gnused
      nushell
      piPkg
      restic
      tailscale
      config.nix.package
    ];

    serviceConfig = {
      Type = "simple";
      User = "admin";
      Group = "users";
      WorkingDirectory = daguDir;
      EnvironmentFile = daguEnvFile;
      ExecStart = "${daguPkg}/bin/dagu start-all";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  services.nginx = {
    enable = true;

    virtualHosts."dagu.kube-stack.org" = {
      forceSSL = true;
      enableACME = true;
      acmeRoot = null;

      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString daguPort}";
        proxyWebsockets = true;
        recommendedProxySettings = true;
        extraConfig = ''
          proxy_buffering off;
          proxy_cache off;
          proxy_read_timeout 3600s;
        '';
      };
    };
  };
}
