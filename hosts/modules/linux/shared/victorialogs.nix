{config, ...}: {
  services.nginx = {
    enable = true;

    virtualHosts = {
      "logs.kube-stack.org" = {
        forceSSL = true;
        enableACME = true;
        acmeRoot = null;

        locations."/" = {
          # A URI in proxy_pass forwards the same normalized path checked here.
          proxyPass = "http://${config.services.victorialogs.listenAddress}/";
          extraConfig = ''
            if ($uri !~ "^/(?:health|metrics|select/vmui(?:/.*)?|select/logsql/[^/]+|insert/opentelemetry/v1/logs)?$") {
              return 404;
            }
            proxy_set_header AccountID 0;
            proxy_set_header ProjectID 0;
            proxy_set_header X-Scope-OrgID "";
          '';
        };
      };
    };
  };

  services.victorialogs = {
    enable = true;
    listenAddress = "127.0.0.1:9428";

    extraOptions = [
      "-retentionPeriod=1w"
      "-maxBackfillAge=1h"
    ];
  };
}
