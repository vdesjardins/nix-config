{config, ...}: {
  services.nginx = {
    enable = true;

    virtualHosts."logs.kube-stack.org" = {
      forceSSL = true;
      enableACME = true;
      acmeRoot = null;

      locations."/" = {
        proxyPass = "http://${config.services.victorialogs.listenAddress}";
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
