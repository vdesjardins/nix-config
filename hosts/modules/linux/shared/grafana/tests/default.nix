{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  ifaces = import ../lib/interfaces.nix;

  evalHost = extra:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules =
        [
          ../default.nix
          {
            system.stateVersion = "24.11";
            networking.hostName = "test-host";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
          }
        ]
        ++ extra;
    }).config;

  base = evalHost [];

  rulesFragment = {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "a";
        folder = ifaces.folders.logs;
        interval = "1m";
        rules = [];
      }
    ];
  };
  contactFragment = {
    services.grafana.provision.alerting.contactPoints.settings.contactPoints = [
      {
        name = "b";
        receivers = [];
      }
    ];
  };
  both = evalHost [rulesFragment contactFragment];
  dsByName = cfg:
    lib.listToAttrs (map (d: lib.nameValuePair d.name d.uid)
      cfg.services.grafana.provision.datasources.settings.datasources);

  labels = ifaces.targetLabels {
    service = "x";
    type = "t";
  };
  ruleData = ifaces.logsStatsRuleData {
    expr = "severity:error | stats count()";
    threshold = 2;
  };

  vmTargets = flake.nixosConfigurations.falcon.config.services.victoriametrics.prometheusConfig.scrape_configs;
  localJobs = lib.filter (j: lib.elem j.job_name ["dagu" "victorialogs" "cadvisor"]) vmTargets;
in {
  systems = ["x86_64-linux"];

  assertions = {
    datasource-uids-stable =
      dsByName base
      == {
        Prometheus = "prometheus";
        VictoriaLogs = "victorialogs";
        VictoriaMetrics = "victoriametrics";
        VictoriaTraces = "VictoriaTraces";
      };

    no-fragments-leaves-alerting-unprovisioned =
      base.services.grafana.provision.alerting.rules.settings
      == null
      && base.services.grafana.provision.alerting.contactPoints.settings == null;

    fragments-compose-independently =
      (builtins.length both.services.grafana.provision.alerting.rules.settings.groups == 1)
      && (builtins.length both.services.grafana.provision.alerting.contactPoints.settings.contactPoints == 1);

    target-labels-pin-instance-and-host =
      labels.instance == "falcon" && labels.host == "falcon" && labels.service == "x";

    local-scrape-jobs-label-targets-not-metrics =
      builtins.length localJobs
      == 3
      && lib.all (j: (builtins.head j.static_configs).labels.instance == "falcon" && !(j ? metric_relabel_configs && lib.any (r: r.target_label or "" == "instance") j.metric_relabel_configs)) localJobs;

    logs-rule-uses-stats-query-type =
      (builtins.elemAt ruleData 0).model.queryType == "stats" && (builtins.elemAt ruleData 0).datasourceUid == "victorialogs";

    syslog-severity-maps-into-normalized-set =
      lib.all (v: lib.elem v ifaces.logSeverities) (lib.attrValues ifaces.syslogSeverity);
  };

  checks.alert-query-probe = let
    inherit (pkgs) grafana;
    plugin = pkgs.grafanaPlugins.victoriametrics-logs-datasource;
  in
    pkgs.runCommand "grafana-victorialogs-alert-query-probe"
    {
      nativeBuildInputs = [grafana pkgs.victorialogs pkgs.curl pkgs.jq pkgs.bash];
      GRAFANA_HOME = "${grafana}/share/grafana";
      VL_PLUGIN_DIR = "${plugin}";
    }
    ''
      bash ${./alert-query-probe.sh} | tee log
      ! grep -q '^FAIL' log
      touch $out
    '';
}
