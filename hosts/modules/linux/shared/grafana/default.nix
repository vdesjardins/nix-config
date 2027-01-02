{
  config,
  pkgs,
  lib,
  ...
}: let
  dashLib = import ./lib {inherit pkgs lib;};
  ifaces = import ./lib/interfaces.nix;

  fragmentDir = ./fragments;
  fragments =
    lib.mapAttrsToList (name: _: fragmentDir + "/${name}")
    (lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".nix" name)
      (builtins.readDir fragmentDir));

  dashboardConfigs = {
    pi-agent-overview = {
      path = ./dashboards/pi-agent-overview.json;
      transform = dashLib.setUid "pi-agent-overview";
    };
    omada-gateway = {
      path = ./dashboards/omada-gateway.json;
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "omada-gateway")
        ];
    };
    omada-snmp = {
      path = ./dashboards/omada-snmp.json;
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "omada-snmp")
        ];
    };
    cadvisor = {
      id = 14282;
      version = 1;
      sha256 = "sha256-dqhaC4r4rXHCJpASt5y3EZXW00g5fhkQM+MgNcgX1c0=";
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "cadvisor")
          (dashLib.replaceDatasources [
            {
              key = "DS_PROMETHEUS";
              value = "Prometheus";
            }
          ])
        ];
    };
    snmp = {
      id = 11169;
      version = 1;
      sha256 = "sha256-jBu085fKbr5aamsG4NLfLsOdz34AHayv+JM2h+dIgTI=";
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "snmp")
          (dashLib.replaceDatasources [
            {
              key = "DS_PROMETHEUS";
              value = "Prometheus";
            }
          ])
        ];
    };
    victoriametrics = {
      id = 10229;
      version = 46;
      sha256 = "sha256-uRUDxlOcfq5hhl/OeclVuR9boEYveLpDSL/r3sg69qQ=";
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "victoriametrics")
          (
            d:
              d
              // {
                templating =
                  d.templating
                  // {
                    list =
                      (map (var: var // {current = {};}) (builtins.filter (var: var.name == "ds") d.templating.list))
                      ++ [
                        {
                          name = "job";
                          type = "query";
                          datasource = {
                            type = "prometheus";
                            uid = "$ds";
                          };
                          query = "label_values(vm_app_version{version=~\".*\"}, job)";
                          refresh = 1;
                          includeAll = false;
                        }
                      ]
                      ++ (builtins.filter (var: (var.name != "job" && var.name != "ds")) d.templating.list);
                  };
              }
          )
        ];
    };
    victorialogs = {
      id = 22084;
      version = 9;
      sha256 = "sha256-Ka4qzslO/H0S8czjUvCyIW5JAWXm0uObgGb3kqtULs8=";
      transform = dashboard:
        lib.pipe dashboard [
          (dashLib.setUid "victorialogs")
          (dashLib.replaceDatasources [
            {
              key = "DS_PROMETHEUS";
              value = "Prometheus";
            }
          ])
          (
            d:
              d
              // {
                templating =
                  d.templating
                  // {
                    list =
                      (map (var: var // {current = {};}) (builtins.filter (var: var.name == "ds") d.templating.list))
                      ++ [
                        {
                          name = "job";
                          type = "query";
                          datasource = {
                            type = "prometheus";
                            uid = "$ds";
                          };
                          query = "label_values(vm_app_version{version=~\".*\"}, job)";
                          refresh = 1;
                          includeAll = false;
                        }
                      ]
                      ++ (builtins.filter (var: (var.name != "job" && var.name != "ds")) d.templating.list);
                  };
              }
          )
        ];
    };
  };

  mkDashboardProvider = name: dashCfg: let
    dashboardPath =
      if dashCfg ? id
      then
        dashLib.fetchDashboard {
          inherit name;
          inherit (dashCfg) id version sha256;
        }
      else if dashCfg ? url
      then
        dashLib.fetchDashboardFromUrl {
          inherit name;
          inherit (dashCfg) url sha256;
        }
      else dashCfg.path or (throw "Dashboard ${name} must have either 'id', 'url', or 'path'");
  in
    dashLib.dashboardEntry {
      inherit name;
      path = dashboardPath;
      inherit (dashCfg) transform;
    };

  dashboardProviders = lib.mapAttrsToList mkDashboardProvider dashboardConfigs;
in {
  imports = fragments;

  services = {
    nginx = {
      enable = true;

      virtualHosts."grafana.kube-stack.org" = {
        forceSSL = true;
        enableACME = true;
        acmeRoot = null;

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.grafana.settings.server.http_port}";
          proxyWebsockets = true;
          recommendedProxySettings = true;
        };
      };
    };

    victoriametrics.prometheusConfig.scrape_configs = [
      {
        job_name = "grafana";
        scrape_interval = "15s";
        static_configs = [
          {
            targets = ["127.0.0.1:${toString config.services.grafana.settings.server.http_port}"];
            labels = ifaces.targetLabels {
              service = "grafana";
              type = "observability";
            };
          }
        ];
      }
    ];

    grafana = {
      enable = true;

      settings = {
        server = {
          domain = "grafana.kube-stack.org";
          http_port = 3000;
          http_addr = "127.0.0.1";
        };
        security = {
          # TODO: configure secret key
          secret_key = "";
        };
      };

      declarativePlugins = [
        pkgs.grafanaPlugins.jaeger
        pkgs.grafanaPlugins.prometheus
        pkgs.grafanaPlugins.victoriametrics-logs-datasource
        pkgs.grafanaPlugins.victoriametrics-metrics-datasource
      ];

      provision = {
        enable = true;

        datasources.settings = {
          datasources = [
            {
              name = "Prometheus";
              uid = ifaces.datasources.metrics;
              type = "prometheus";
              url = "https://metrics.kube-stack.org";
              isDefault = true;
            }
            {
              name = "VictoriaLogs";
              uid = ifaces.datasources.logs;
              type = "victoriametrics-logs-datasource";
              access = "proxy";
              url = "http://logs.kube-stack.org";
            }
            {
              name = "VictoriaMetrics";
              uid = ifaces.datasources.vmMetrics;
              type = "victoriametrics-metrics-datasource";
              access = "proxy";
              url = "http://metrics.kube-stack.org";
            }
            {
              name = "VictoriaTraces";
              uid = ifaces.datasources.traces;
              type = "jaeger";
              access = "proxy";
              url = "http://127.0.0.1:10428/select/jaeger";
            }
          ];
        };

        dashboards.settings.providers = dashboardProviders;
      };
    };
  };
}
