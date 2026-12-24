{config, ...}: let
  ifaces = import ./grafana/lib/interfaces.nix;
in {
  services.nginx = {
    enable = true;

    virtualHosts."metrics.kube-stack.org" = {
      forceSSL = true;
      enableACME = true;
      acmeRoot = null;

      locations."/" = {
        # A URI in proxy_pass forwards the same normalized path checked here.
        proxyPass = "http://${config.services.victoriametrics.listenAddress}/";
        extraConfig = ''
          if ($uri !~ "^/(?:health|metrics|vmui(?:/.*)?|opentelemetry/v1/metrics|(?:prometheus/)?api/v1/(?:query|query_range|query_exemplars|series|series/count|labels|label/[^/]+/values|metadata|status/(?:buildinfo|tsdb|metric_names_stats)|export(?:/csv|/native)?))?$") {
            return 404;
          }
        '';
      };
    };
  };

  services.victoriametrics = {
    enable = true;
    listenAddress = "127.0.0.1:8428";

    retentionPeriod = "35d";

    extraOptions = [
      "-loggerLevel=WARN"
      "-selfScrapeInterval=15s"
    ];

    prometheusConfig = {
      scrape_configs = [
        {
          job_name = "dagu";
          scrape_interval = "15s";
          metrics_path = "/api/v1/metrics";
          static_configs = [
            {
              targets = ["127.0.0.1:8091"];
              labels = ifaces.targetLabels {
                service = "dagu";
                type = "workflow";
              };
            }
          ];
        }
        {
          job_name = "victorialogs";
          scrape_interval = "15s";
          static_configs = [
            {
              targets = ["${config.services.victorialogs.listenAddress}"];
              labels = ifaces.targetLabels {
                service = "vl";
                type = "logging";
              };
            }
          ];
        }
        {
          job_name = "cadvisor";
          scrape_interval = "15s";
          static_configs = [
            {
              targets = ["localhost:${toString config.services.cadvisor.port}"];
              labels = ifaces.targetLabels {
                service = "cadvisor";
                type = "container";
              };
            }
          ];
          # cAdvisor already sets `name` to the Podman container name. Fall back
          # to the cgroup path only where it is empty (plain systemd services),
          # and drop the duplicate series cAdvisor emits for each `<cgroup>/`.
          metric_relabel_configs = [
            {
              source_labels = ["id"];
              regex = ".+/";
              action = "drop";
            }
            {
              source_labels = ["name" "id"];
              regex = ";(.+)";
              target_label = "name";
              replacement = "$1";
              action = "replace";
            }
          ];
        }
        {
          job_name = "snmp-exporter";
          scrape_interval = "15s";
          static_configs = [
            {
              targets = ["127.0.0.1:9116"];
              labels = {
                type = "snmp-exporter";
              };
            }
          ];
        }
        {
          job_name = "snmp";
          scrape_interval = "15s";
          static_configs = [
            {
              targets = ["10.0.0.2"];
              labels = {
                type = "network-switch";
              };
            }
          ];
          metrics_path = "/snmp";
          params = {
            auth = ["trendnet_switch_v2"];
            module = ["if_mib"];
          };
          relabel_configs = [
            {
              source_labels = ["__address__"];
              target_label = "__param_target";
            }
            {
              source_labels = ["__param_target"];
              target_label = "instance";
            }
            {
              target_label = "__address__";
              replacement = "127.0.0.1:9116";
            }
          ];
        }
        {
          job_name = "snmp-gateway";
          scrape_interval = "15s";
          scrape_timeout = "10s";
          static_configs = [
            {
              targets = ["10.0.0.1"];
              labels = {
                device = "UCG-Max";
                type = "network-gateway";
              };
            }
          ];
          metrics_path = "/snmp";
          params = {
            auth = ["ucg_v2"];
            module = ["if_mib,hrDevice,hrStorage,hrSystem,ucd_system"];
          };
          relabel_configs = [
            {
              source_labels = ["__address__"];
              target_label = "__param_target";
            }
            {
              source_labels = ["__param_target"];
              target_label = "instance";
            }
            {
              target_label = "__address__";
              replacement = "127.0.0.1:9116";
            }
          ];
        }
        {
          job_name = "snmp-eap";
          scrape_interval = "15s";
          static_configs = [
            {
              targets = ["10.0.0.104" "10.0.0.109"];
              labels = {
                type = "network-eap";
              };
            }
          ];
          metrics_path = "/snmp";
          params = {
            auth = ["omada_eap_v2"];
            module = ["if_mib"];
          };
          relabel_configs = [
            {
              source_labels = ["__address__"];
              target_label = "__param_target";
            }
            {
              source_labels = ["__param_target"];
              target_label = "instance";
            }
            {
              target_label = "__address__";
              replacement = "127.0.0.1:9116";
            }
          ];
        }
      ];
    };
  };
}
