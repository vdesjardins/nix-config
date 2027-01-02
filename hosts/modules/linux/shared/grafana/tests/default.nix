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

  probeHost = evalHost [
    {
      modules.grafanaDiscordNotifications = {
        webhookFile = "/tmp/falcon-probe/discord-webhook";
        maintenanceWindows = [
          {
            weekdays = ["monday"];
            times = [
              {
                start_time = "02:00";
                end_time = "03:00";
              }
            ];
          }
        ];
      };
    }
  ];
  probeAlerting = probeHost.services.grafana.provision.alerting;
  asJson = name: settings: pkgs.writeText "${name}.yaml" (builtins.toJSON settings);

  disabled = evalHost [
    {
      modules = {
        grafanaDiscordNotifications.enable = false;
        grafanaExternalWatchdog.enable = false;
        grafanaAuditAlerts.enable = false;
      };
    }
  ];
  noWatchdog = evalHost [{modules.grafanaExternalWatchdog.enable = false;}];
  auditHost = evalHost [
    {
      modules.grafanaAuditAlerts = {
        enable = true;
        expectedHosts = ["alpha" "silent"];
      };
      modules.grafanaDiscordNotifications = {
        webhookFile = "/tmp/falcon-audit-probe/ops";
        auditEvents = {
          enable = true;
          webhookFile = "/tmp/falcon-audit-probe/events";
        };
      };
    }
  ];
  auditGroup = lib.findFirst (g: g.name == "audit-security") null auditHost.services.grafana.provision.alerting.rules.settings.groups;
  auditAlerting = auditHost.services.grafana.provision.alerting;
  auditDs = lib.findFirst (d: d.uid == ifaces.datasources.auditLogs) null auditHost.services.grafana.provision.datasources.settings.datasources;
  falconAuditGroup = lib.findFirst (g: g.name == "audit-security") null flake.nixosConfigurations.falcon.config.services.grafana.provision.alerting.rules.settings.groups;
  smartHost = evalHost [{modules.grafanaSmartAlerts.enable = true;}];
  smartGroup = lib.findFirst (g: g.name == "smartd") null smartHost.services.grafana.provision.alerting.rules.settings.groups;
  auditFragmentText = builtins.readFile ../fragments/audit.nix;
  withEsphomeAlerts = evalHost [{modules.grafanaEsphomeAlerts.enable = true;}];
  esphomeGroup = builtins.head (builtins.filter (g: g.name == "esphome") withEsphomeAlerts.services.grafana.provision.alerting.rules.settings.groups);
  withNotifHealth = evalHost [{modules.grafanaNotificationHealthAlerts.enable = true;}];
  notifHealthGroup = lib.findFirst (g: g.name == "grafana-notification-health") null withNotifHealth.services.grafana.provision.alerting.rules.settings.groups;
  falconNotifHealthGroup = lib.findFirst (g: g.name == "grafana-notification-health") null flake.nixosConfigurations.falcon.config.services.grafana.provision.alerting.rules.settings.groups;
  alerting = base.services.grafana.provision.alerting;
  policy = builtins.head alerting.policies.settings.policies;
  routeFor = sev: builtins.head (builtins.filter (r: (builtins.head r.object_matchers) == ["severity" "=" sev]) policy.routes);
  receiver = builtins.head (builtins.head alerting.contactPoints.settings.contactPoints).receivers;
  generated = builtins.toJSON {inherit (alerting) contactPoints policies templates muteTimings;};
  probeRoutes = builtins.head probeAlerting.policies.settings.policies;
  probeRoute = sev: builtins.head (builtins.filter (r: (builtins.head r.object_matchers) == ["severity" "=" sev]) probeRoutes.routes);

  vmTargets = flake.nixosConfigurations.falcon.config.services.victoriametrics.prometheusConfig.scrape_configs;
  localJobs = lib.filter (j: lib.elem j.job_name ["dagu" "victorialogs" "cadvisor" "grafana"]) vmTargets;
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
      disabled.services.grafana.provision.alerting.rules.settings
      == null
      && disabled.services.grafana.provision.alerting.contactPoints.settings == null;

    fragments-compose-independently =
      (builtins.length both.services.grafana.provision.alerting.rules.settings.groups == 2)
      && (builtins.length both.services.grafana.provision.alerting.contactPoints.settings.contactPoints == 2);

    watchdog-rule-is-info-and-droppable =
      (builtins.head (builtins.head base.services.grafana.provision.alerting.rules.settings.groups).rules).labels.severity
      == "info"
      && noWatchdog.services.grafana.provision.alerting.rules.settings == null;

    smart-alerts-opt-in-and-follow-contract =
      !(lib.any (g: g.name == "smartd") base.services.grafana.provision.alerting.rules.settings.groups)
      && builtins.length smartGroup.rules == 6
      && lib.all (r: r.labels.service == "smartd" && !(r.labels ? host) && r.noDataState == "OK" && r.annotations.summary != "") smartGroup.rules;

    smart-route-repeats-daily-and-resolves = let
      route = builtins.head policy.routes;
    in
      route.object_matchers
      == [["service" "=" "smartd"]]
      && route.repeat_interval == "24h"
      && route.receiver == (builtins.head alerting.contactPoints.settings.contactPoints).name
      && !receiver.disableResolveMessage;

    esphome-alerts-opt-in-and-follow-contract =
      !(lib.any (g: g.name == "esphome") base.services.grafana.provision.alerting.rules.settings.groups)
      && builtins.length esphomeGroup.rules == 2
      && lib.all (r: r.labels.service == "esphome" && r.labels.host == "falcon" && r.labels.severity == "warning" && r.annotations ? summary) esphomeGroup.rules;

    esphome-entity-contract-alerts-once-per-host = let
      rule = lib.findFirst (r: r.uid == "esphome-ha-entity-missing") null esphomeGroup.rules;
      query = builtins.elemAt rule.data 0;
      threshold = builtins.head (builtins.elemAt rule.data 1).model.conditions;
    in
      query.model.expr
      == "sum by (host) (esphome_ha_entity_present == bool 0)"
      && threshold.evaluator
      == {
        type = "gt";
        params = [0];
      }
      && rule."for" == "5m"
      && rule.noDataState == "OK"
      && rule.execErrState == "Error";

    target-labels-pin-instance-and-host =
      labels.instance == "falcon" && labels.host == "falcon" && labels.service == "x";

    local-scrape-jobs-label-targets-not-metrics =
      builtins.length localJobs
      == 4
      && lib.all (j: (builtins.head j.static_configs).labels.instance == "falcon" && !(j ? metric_relabel_configs && lib.any (r: r.target_label or "" == "instance") j.metric_relabel_configs)) localJobs;

    notification-health-alerts-opt-in-and-follow-contract = let
      rule = builtins.head notifHealthGroup.rules;
    in
      !(lib.any (g: g.name == "grafana-notification-health") base.services.grafana.provision.alerting.rules.settings.groups)
      && notifHealthGroup != null
      && falconNotifHealthGroup != null
      && notifHealthGroup.folder == ifaces.folders.pipeline
      && builtins.length notifHealthGroup.rules == 1
      && rule.labels
      == {
        host = "falcon";
        service = "grafana";
        severity = "warning";
      }
      && rule.noDataState == "OK"
      && rule.execErrState == "Error"
      && rule.annotations.summary != ""
      && lib.hasInfix "grafana_alerting_notifications_failed_total" (builtins.head rule.data).model.expr;

    logs-rule-uses-stats-query-type =
      (builtins.elemAt ruleData 0).model.queryType == "stats" && (builtins.elemAt ruleData 0).datasourceUid == "victorialogs";

    discord-disabled-removes-contributions =
      disabled.services.grafana.provision.alerting.contactPoints.settings
      == null
      && disabled.services.grafana.provision.alerting.policies.settings == null
      && disabled.services.grafana.provision.alerting.templates.settings == null
      && !(disabled.systemd.paths ? grafana-discord-webhook)
      && !(disabled.system.activationScripts ? grafana-discord-webhook);

    discord-webhook-read-from-file-not-store =
      receiver.type
      == "discord"
      && lib.hasPrefix "$__file{/var/lib/grafana/secrets/" receiver.settings.url
      && !(lib.hasInfix "discord.com" generated)
      && !(lib.hasInfix "webhooks" generated);

    discord-resolved-messages-enabled = receiver.disableResolveMessage == false;

    policy-groups-by-host-service-alertname = policy.group_by == ["host" "service" "alertname"];

    policy-bounds-timers =
      policy.group_wait
      == "30s"
      && policy.group_interval == "5m"
      && policy.repeat_interval == "12h"
      && (routeFor "critical").repeat_interval == "4h"
      && (routeFor "warning").group_wait == "1m"
      && (routeFor "warning").group_interval == "10m"
      && (routeFor "warning").repeat_interval == "24h";

    info-alerts-always-muted = (routeFor "info").mute_time_intervals == ["falcon-mute-all"];

    critical-is-never-in-maintenance =
      (routeFor "critical" ? mute_time_intervals)
      == false
      && (probeRoute "warning").mute_time_intervals == ["falcon-maintenance"]
      && (routeFor "warning").mute_time_intervals == [];

    # Grafana expands `$VAR` in provisioning files; the template must not use any.
    template-has-no-provisioning-expansion =
      !(lib.hasInfix "$" (builtins.head alerting.templates.settings.templates).template);

    template-neutralises-mentions =
      lib.hasInfix ''reReplaceAll "@"'' (builtins.head alerting.templates.settings.templates).template;

    external-url-feeds-root-url =
      base.services.grafana.settings.server.root_url == "https://grafana.kube-stack.org/";

    activation-script-never-prints-url = let
      text = base.system.activationScripts.grafana-discord-webhook.text;
    in
      !(lib.hasInfix "echo \"$url" text) && !(lib.hasInfix "echo $url" text);

    syslog-severity-maps-into-normalized-set =
      lib.all (v: lib.elem v ifaces.logSeverities) (lib.attrValues ifaces.syslogSeverity);

    audit-disabled-by-default =
      !(lib.any (d: d.uid == ifaces.datasources.auditLogs) base.services.grafana.provision.datasources.settings.datasources)
      && !(lib.any (g: g.name == "audit-security") base.services.grafana.provision.alerting.rules.settings.groups);

    audit-route-is-dedicated-and-precedes-severity-routing = let
      route = builtins.head (builtins.head auditAlerting.policies.settings.policies).routes;
      contact = lib.findFirst (c: c.name == route.receiver) null auditAlerting.contactPoints.settings.contactPoints;
    in
      route.receiver
      == "falcon-audit-discord"
      && route.group_by == ["alertname" "host"]
      && route.group_wait == "30s"
      && route.group_interval == "5m"
      && route.repeat_interval == "24h"
      && builtins.elem ["audit_notification" "=" ifaces.auditEventRoute] route.object_matchers
      && (builtins.head contact.receivers).disableResolveMessage
      && builtins.length alerting.contactPoints.settings.contactPoints == 1
      && lib.all (r: (r.labels.audit_notification or null == ifaces.auditEventRoute) == !(lib.hasPrefix "audit-silent-host-" r.uid)) auditGroup.rules;

    audit-enabled-provisions-datasource-and-rules =
      auditDs
      != null
      && auditDs.url == "http://127.0.0.1:9428"
      && auditDs.jsonData.multitenancyHeaders
      == {
        AccountID = "1";
        ProjectID = "0";
      }
      && auditGroup != null
      && auditGroup.folder == ifaces.folders.security
      && builtins.length auditGroup.rules == 8
      && lib.all (r:
        (builtins.elemAt r.data 0).datasourceUid
        == ifaces.datasources.auditLogs
        && (builtins.elemAt r.data 0).model.queryType == "stats"
        && r.execErrState == "Error"
        && r.labels.service == "auditd"
        && lib.elem r.labels.severity ifaces.severities
        && r.annotations.logs_datasource == ifaces.datasources.auditLogs
        && r.annotations.logs_query != ""
        && r.annotations.summary != "")
      auditGroup.rules;

    falcon-audit-silence-tolerates-workstation-downtime = let
      ruleFor = host: lib.findFirst (r: r.uid == "audit-silent-host-${host}") null falconAuditGroup.rules;
      windowFor = host: (builtins.head (ruleFor host).data).relativeTimeRange.from;
    in
      windowFor "falcon"
      == 3600
      && windowFor "v" == 86400
      && (ruleFor "v")."for" == "5m";

    falcon-audit-daemon-state-stays-on-operations-route = let
      rule = lib.findFirst (r: r.uid == "audit-daemon-inactive-falcon") null falconAuditGroup.rules;
    in
      rule
      != null
      && !(rule.labels ? audit_notification)
      && rule."for" == "5m"
      && lib.hasInfix ''name="auditd.service",state="active"'' (builtins.head rule.data).model.expr
      && builtins.elem "auditd.service" flake.nixosConfigurations.falcon.config.modules.hostMetrics.systemdUnits;

    audit-fragment-has-no-hardcoded-hostnames =
      !(lib.hasInfix ''"falcon"'' auditFragmentText)
      && !(lib.hasInfix ''"v"'' auditFragmentText);
  };

  checks = {
    notification-probe = let
      inherit (pkgs) grafana;
    in
      pkgs.runCommand "grafana-discord-notification-probe"
      {
        nativeBuildInputs = [grafana pkgs.python3 pkgs.curl pkgs.jq pkgs.bash pkgs.coreutils pkgs.gnugrep];
        GRAFANA_HOME = "${grafana}/share/grafana";
        PROV_CONTACT = asJson "contact" probeAlerting.contactPoints.settings;
        PROV_POLICY = asJson "policy" probeAlerting.policies.settings;
        PROV_TEMPLATES = asJson "templates" probeAlerting.templates.settings;
        PROV_MUTE = asJson "mute" probeAlerting.muteTimings.settings;
        WEBHOOK_FILE = "/tmp/falcon-probe/discord-webhook";
        MOCK = ./discord-mock.py;
      }
      ''
        bash ${./notification-probe.sh} | tee log
        ! grep -q '^FAIL' log
        touch $out
      '';

    activation-probe =
      pkgs.runCommand "grafana-discord-activation-probe"
      {
        nativeBuildInputs = [pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.diffutils];
        SCRIPT = pkgs.writeText "activate" base.system.activationScripts.grafana-discord-webhook.text;
        AUDIT_SCRIPT = pkgs.writeText "activate-audit" (evalHost [{modules.grafanaDiscordNotifications.auditEvents.enable = true;}]).system.activationScripts.grafana-audit-discord-webhook.text;
        PASSAGE = "${pkgs.passage}";
      }
      ''
        bash ${./activation-probe.sh} | tee log
        ! grep -q '^FAIL' log
        touch $out
      '';

    alert-query-probe = let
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

    smart-alert-probe = let
      inherit (pkgs) grafana;
    in
      pkgs.runCommand "grafana-smart-alert-probe" {
        nativeBuildInputs = [grafana pkgs.victoriametrics pkgs.curl pkgs.jq pkgs.bash];
        GRAFANA_HOME = "${grafana}/share/grafana";
        PROM_PLUGIN_DIR = "${pkgs.grafanaPlugins.prometheus}";
        PROV_RULES = asJson "smart-rules" {groups = [smartGroup];};
      } ''
        bash ${./smart-alert-probe.sh}
        touch "$out"
      '';

    audit-alert-probe = let
      inherit (pkgs) grafana;
      plugin = pkgs.grafanaPlugins.victoriametrics-logs-datasource;
    in
      pkgs.runCommand "grafana-audit-alert-probe"
      {
        nativeBuildInputs = [grafana pkgs.victorialogs pkgs.curl pkgs.jq pkgs.bash pkgs.python3];
        GRAFANA_HOME = "${grafana}/share/grafana";
        VL_PLUGIN_DIR = "${plugin}";
        PROV_DATASOURCES = asJson "audit-datasources" auditHost.services.grafana.provision.datasources.settings;
        PROV_RULES = asJson "audit-rules" auditAlerting.rules.settings;
        PROV_CONTACT = asJson "audit-contact" auditAlerting.contactPoints.settings;
        PROV_POLICY = asJson "audit-policy" auditAlerting.policies.settings;
        PROV_TEMPLATES = asJson "audit-templates" auditAlerting.templates.settings;
        PROV_MUTE = asJson "audit-mute" auditAlerting.muteTimings.settings;
        MOCK = ./discord-mock.py;
      }
      ''
        bash ${./audit-alert-probe.sh}
        touch $out
      '';
  };
}
