# Grafana-managed audit alerting rules and private VictoriaLogs Audit data source
# (nix-ap8.4). Follows ADR 0012 (Grafana alerting directly against VictoriaLogs,
# no vmalert/Alertmanager) and routes through the shared Discord notification
# policy in notifications.nix.
{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaAuditAlerts;
  ifaces = import ../lib/interfaces.nix;
  inherit (lib) mkEnableOption mkIf mkOption types;

  mkEventRule = {
    uid,
    title,
    severity,
    filter,
    summary,
    threshold ? 0,
  }: {
    inherit uid title;
    condition = "C";
    data = ifaces.logsStatsRuleData {
      datasourceUid = ifaces.datasources.auditLogs;
      expr = "${filter} | stats by (host) count() as events";
      inherit threshold;
      window = cfg.eventWindowSeconds;
    };
    # Empty `stats by (host)` means zero matching suspicious events.
    noDataState = "OK";
    execErrState = "Error";
    "for" = "0s";
    labels = {
      service = "auditd";
      inherit severity;
    };
    annotations = {
      inherit summary;
      logs_datasource = ifaces.datasources.auditLogs;
      logs_query = filter;
    };
  };

  # Per-host `stats count()` without `by (...)` always emits a scalar (0 when
  # silent), avoiding ADR 0012's empty-group limitation on grouped LogsQL stats.
  mkSilentHostRule = hostName: let
    filter = ''source:="audit" host:="${hostName}"'';
    window = cfg.silentHostWindowOverrides.${hostName} or cfg.silentHostWindowSeconds;
  in {
    uid = "audit-silent-host-${hostName}";
    title = "auditd: silent host (${hostName})";
    condition = "C";
    data = ifaces.logsStatsRuleData {
      datasourceUid = ifaces.datasources.auditLogs;
      expr = "${filter} | stats count() as events";
      threshold = 1;
      evaluator = "lt";
      inherit window;
    };
    noDataState = "Alerting";
    execErrState = "Error";
    "for" = "5m";
    labels = {
      host = hostName;
      service = "auditd";
      severity = "warning";
    };
    annotations = {
      summary = "No audit events received from ${hostName} in the last ${toString (window / 60)} minutes.";
      logs_datasource = ifaces.datasources.auditLogs;
      logs_query = filter;
    };
  };

  eventRules = [
    (mkEventRule {
      uid = "audit-privilege-failure";
      title = "auditd: sudo/su failure";
      severity = "warning";
      filter = ''source:="audit" ((_msg:~"type=(USER_AUTH|USER_CMD|USER_ACCT)\\b" _msg:~"exe=\"[^\"]*/(sudo|sudoedit|su)\"" _msg:"res=failed") OR (audit_key:="privilege_exec" _msg:"success=no"))'';
      summary = "Failed sudo/su authentication or privilege execution recorded by auditd.";
    })
    (mkEventRule {
      uid = "audit-ssh-change";
      title = "auditd: ssh authorized_keys or sshd config changed";
      severity = "critical";
      filter = ''source:="audit" _msg:"type=PATH" _msg:~"nametype=(CREATE|NORMAL|DELETE)" _msg:~"name=\"(/etc/ssh/[^\"]+|([^\"]*/)?(\\.ssh/authorized_keys|authorized_keys|sshd_config))\""'';
      summary = "Modification to SSH authorized_keys or /etc/ssh configuration recorded by auditd.";
    })
    (mkEventRule {
      uid = "audit-systemd-unit-created";
      title = "auditd: new systemd unit or timer";
      severity = "warning";
      filter = ''source:="audit" _msg:"type=PATH" _msg:"nametype=CREATE" _msg:~"name=\"([^\"]*/)?[^\"]+\\.(service|timer|socket|path)\""'';
      summary = "New systemd unit or timer file created under a watched persistence path.";
    })
    (mkEventRule {
      uid = "audit-kernel-module";
      title = "auditd: kernel module loaded or unloaded";
      severity = "warning";
      filter = ''source:="audit" audit_key:="kernel_module"'';
      summary = "Kernel module load or unload syscall recorded by auditd.";
    })
    (mkEventRule {
      uid = "audit-config-or-stopped";
      title = "auditd: config changed or daemon stopped";
      severity = "critical";
      filter = ''source:="audit" (audit_key:="audit_config" OR _msg:~"type=(CONFIG_CHANGE|DAEMON_END|DAEMON_ABORT|DAEMON_CONFIG)\\b" OR (_msg:"type=SERVICE_STOP" _msg:"unit=auditd"))'';
      summary = "Audit configuration changed or auditd stopped/aborted.";
    })
    (mkEventRule {
      uid = "audit-backlog-lost";
      title = "auditd: backlog or daemon lost events";
      severity = "critical";
      filter = ''source:="audit" (_msg:~"type=DAEMON_ERR\\b" OR _msg:~"audit_lost=[1-9]" OR _msg:"backlog limit exceeded" OR _msg:"kauditd hold queue overflow" OR _msg:"dropping event")'';
      summary = "Audit daemon error or kernel audit backlog dropped events.";
    })
  ];

  silentHostRules = map mkSilentHostRule cfg.expectedHosts;
in {
  options.modules.grafanaAuditAlerts = {
    enable = mkEnableOption "Grafana audit alert rules and VictoriaLogs Audit data source";

    victorialogsUrl = mkOption {
      type = types.nonEmptyStr;
      default = "http://127.0.0.1:9428";
      description = "Loopback VictoriaLogs URL used to query the private audit tenant directly.";
    };

    accountId = mkOption {
      type = types.ints.unsigned;
      default = 1;
      description = "VictoriaLogs AccountID header for the private audit tenant.";
    };

    projectId = mkOption {
      type = types.ints.unsigned;
      default = 0;
      description = "VictoriaLogs ProjectID header for the private audit tenant.";
    };

    expectedHosts = mkOption {
      type = types.listOf (types.strMatching "[A-Za-z0-9_-]+");
      default = [];
      description = "Host names monitored for silent-host audit gaps (zero audit events over silentHostWindowSeconds).";
    };

    eventWindowSeconds = mkOption {
      type = types.ints.positive;
      default = 900;
      description = "Lookback window in seconds for suspicious audit event rules.";
    };

    silentHostWindowOverrides = mkOption {
      type = types.attrsOf types.ints.positive;
      default = {};
      description = "Per-host audit silence lookback in seconds, keyed by expected host name.";
    };

    silentHostWindowSeconds = mkOption {
      type = types.ints.positive;
      default = 3600;
      description = "Lookback window in seconds before a host with zero audit events triggers a silent-host alert.";
    };
  };

  config = mkIf cfg.enable {
    services.grafana.provision = {
      datasources.settings.datasources = [
        {
          name = "VictoriaLogs Audit";
          uid = ifaces.datasources.auditLogs;
          type = "victoriametrics-logs-datasource";
          access = "proxy";
          url = cfg.victorialogsUrl;
          jsonData.multitenancyHeaders = {
            AccountID = toString cfg.accountId;
            ProjectID = toString cfg.projectId;
          };
        }
      ];

      alerting.rules.settings.groups = [
        {
          orgId = 1;
          name = "audit-security";
          folder = ifaces.folders.security;
          interval = "1m";
          rules = eventRules ++ silentHostRules;
        }
      ];
    };
  };
}
