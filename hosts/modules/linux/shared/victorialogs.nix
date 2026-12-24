{config, ...}: {
  services.nginx = {
    enable = true;

    virtualHosts = {
      "logs.kube-stack.org" = {
        forceSSL = true;
        enableACME = true;
        acmeRoot = null;

        locations = {
          "/internal/".return = "404";
          "/delete/".return = "404";
          "/" = {
            proxyPass = "http://${config.services.victorialogs.listenAddress}";
            extraConfig = ''
              proxy_set_header AccountID 0;
              proxy_set_header ProjectID 0;
              proxy_set_header X-Scope-OrgID "";
            '';
          };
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
