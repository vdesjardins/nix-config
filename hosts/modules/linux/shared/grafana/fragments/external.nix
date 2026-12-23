# Always-true watchdog rule owned by the external dead-man switch (nix-mm6.13).
# It needs no data source, so Grafana's scheduler keeps advancing
# `grafana_alerting_rule_evaluations_total` even before other tracks add rules;
# external-heartbeat withholds its ping when that counter stalls. Severity
# `info` is muted by the notification policy, so it is never sent to Discord.
{
  config,
  lib,
  ...
}: let
  cfg = config.modules.grafanaExternalWatchdog;
  ifaces = import ../lib/interfaces.nix;
in {
  options.modules.grafanaExternalWatchdog.enable =
    lib.mkEnableOption "always-firing Grafana watchdog rule for the external heartbeat" // {default = true;};

  config = lib.mkIf cfg.enable {
    services.grafana.provision.alerting.rules.settings.groups = [
      {
        orgId = 1;
        name = "external-watchdog";
        folder = ifaces.folders.external;
        interval = "1m";
        rules = [
          {
            uid = "external-watchdog";
            title = "grafana: watchdog";
            condition = "A";
            data = [
              {
                refId = "A";
                datasourceUid = ifaces.datasources.expression;
                model = {
                  refId = "A";
                  type = "math";
                  expression = "1 > 0";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "OK";
            "for" = "0s";
            labels = {
              inherit (ifaces) host;
              service = "grafana";
              severity = "info";
            };
            annotations.summary = "Always firing. Proves Grafana rule evaluation is running (external heartbeat).";
          }
        ];
      }
    ];
  };
}
