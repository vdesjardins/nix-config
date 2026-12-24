{
  flake,
  lib,
  pkgs,
  system,
}: let
  evaluate = modules:
    (flake.inputs.nixpkgs.lib.nixosSystem {inherit system modules;}).config;
  fixture = {
    system.stateVersion = "26.05";
    services.openssh.enable = true;
    services.cron.enable = true;
    users.users.auditee.isNormalUser = true;
  };
  override = {
    modules.auditd = {
      extraRules = ["-a always,exit -F arch=b64 -S reboot -k extra_reboot"];
      backlogLimit = 4096;
      rotation = {
        maxFileSizeMiB = 8;
        files = 5;
        calendar = "weekly";
      };
    };
  };
  baseline = evaluate [fixture];
  disabled = evaluate [fixture ../default.nix override];
  enabled = evaluate [fixture ../default.nix override {modules.auditd.enable = true;}];
  inherit (enabled.security.audit) rules;
  host = flake.nixosConfigurations.v.config;
  falcon = flake.nixosConfigurations.falcon.config;
  shipping = {modules.auditd.shipTo = "http://127.0.0.1:19428/insert/loki/api/v1/push";};
  collectorOff = evaluate [fixture ../default.nix shipping {modules.auditd.enable = true;}];
  auditOff = evaluate [fixture ../default.nix shipping {services.alloy.enable = true;}];
in {
  systems = ["x86_64-linux"];

  assertions = {
    disabledIsInert =
      disabled.security.audit
      == baseline.security.audit
      && disabled.security.auditd == baseline.security.auditd
      && disabled.systemd.tmpfiles.rules == baseline.systemd.tmpfiles.rules
      && !(disabled.systemd.services ? auditd-rotate)
      && !(disabled.systemd.timers ? auditd-rotate);
    enabledStartsAudit = enabled.security.audit.enable && enabled.security.auditd.enable;
    collectorOffIsLocal =
      !collectorOff.services.alloy.enable
      && !(collectorOff.security.auditd.settings ? log_group)
      && !(collectorOff.users.groups ? alloy-audit);
    auditOffDoesNotConfigureCollector =
      !(auditOff.services.alloy.extraConfigFiles ? audit)
      && !(auditOff.users.groups ? alloy-audit)
      && !(builtins.elem "alloy-audit" auditOff.systemd.services.alloy.serviceConfig.SupplementaryGroups);
    productionShipping = lib.all (cfg:
      cfg.services.alloy.enable
      && cfg.services.alloy.extraConfigFiles ? audit
      && cfg.security.auditd.settings.log_group == "alloy-audit"
      && builtins.elem "alloy-audit" cfg.systemd.services.alloy.serviceConfig.SupplementaryGroups) [host falcon];
    backlogOverride = enabled.security.audit.backlogLimit == 4096;
    rotationOverrides =
      enabled.security.auditd.settings.max_log_file
      == 8
      && enabled.security.auditd.settings.num_logs == 5
      && enabled.security.auditd.settings.max_log_file_action == "rotate"
      && enabled.systemd.timers.auditd-rotate.timerConfig.OnCalendar == "weekly";
    extraRulesLast = lib.hasSuffix " -k extra_reboot" (lib.last rules);
    focusedRules = lib.all (rule: builtins.elem rule rules) [
      "-a always,exit -F arch=b64 -F path=/etc/shadow -F perm=wa -k identity"
      "-a always,exit -F arch=b64 -F dir=/etc/ssh -F perm=wa -k ssh"
      "-a always,exit -F arch=b64 -F dir=/home/auditee/.ssh -F perm=wa -k ssh"
      "-a always,exit -F arch=b64 -F dir=/var/cron -F perm=wa -k persistence"
      "-a always,exit -F arch=b64 -F dir=/etc/systemd -F perm=wa -k persistence"
      "-a always,exit -F arch=b64 -F dir=/etc/audit -F perm=wa -k audit_config"
      "-a always,exit -F arch=b64 -S chmod,fchmod -F a1&04000 -k setuid_mode"
      "-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k kernel_module"
      "-a always,exit -F arch=b32 -S ptrace -k ptrace"
    ];
    privilegeExec = lib.count (lib.hasSuffix " -F perm=x -k privilege_exec") rules >= 4;
    noGlobalExec = lib.all (rule: !(lib.hasInfix "execve" rule)) rules;
    hostRetention =
      host.security.auditd.enable
      && host.security.audit.enable
      && host.security.auditd.settings.num_logs == 7
      && host.security.auditd.settings.max_log_file == 8
      && host.systemd.timers.auditd-rotate.timerConfig.OnCalendar == "daily";
  };

  # auditctl -R changes kernel state; use the guest's NixOS rule loader.
  checks.ship-audit = pkgs.testers.runNixOSTest {
    name = "auditd-alloy-victorialogs";
    nodes.machine = {config, ...}: {
      imports = [fixture ../default.nix shipping];
      modules.auditd.enable = true;
      services = {
        alloy = {
          enable = true;
          configPath = config.services.alloy.extraConfigFiles.audit;
          extraFlags = ["--disable-reporting"];
        };
        victorialogs = {
          enable = true;
          listenAddress = "127.0.0.1:9428";
        };
        victoriametrics = {
          enable = true;
          listenAddress = "127.0.0.1:8428";
        };
        nginx = {
          enable = true;
          virtualHosts = {
            inherit (falcon.services.nginx.virtualHosts) audit-ingest;
            public = {
              listen = [
                {
                  addr = "127.0.0.1";
                  port = 18080;
                }
              ];
              inherit (falcon.services.nginx.virtualHosts."logs.kube-stack.org") extraConfig locations;
            };
            metrics = {
              listen = [
                {
                  addr = "127.0.0.1";
                  port = 18081;
                }
              ];
              inherit (falcon.services.nginx.virtualHosts."metrics.kube-stack.org") extraConfig locations;
            };
          };
        };
      };
      environment.systemPackages = [pkgs.curl pkgs.jq];
    };
    testScript = ''
      machine.wait_for_unit("audit-rules-nixos.service")
      machine.wait_for_unit("auditd.service")
      machine.wait_for_unit("alloy.service")
      machine.wait_for_unit("victorialogs.service")
      machine.wait_for_unit("nginx.service")
      machine.wait_for_unit("victoriametrics.service")
      machine.succeed("ip addr add 192.0.2.2/32 dev lo", "ip addr add 100.64.0.2/32 dev lo")
      for port, ingest, blocked in [
          (18080, "/insert/opentelemetry/v1/logs", ["/insert/loki/api/v1/push", "/delete/run_task"]),
          (18081, "/opentelemetry/v1/metrics", ["/api/v1/write", "/prometheus/api/v1/admin/tsdb/delete_series"]),
      ]:
          proxy = f"http://127.0.0.1:{port}"
          machine.wait_until_succeeds(f"curl -fsS {proxy}/health")
          machine.succeed(
              f"test $(curl -sS -o /dev/null -w '%{{http_code}}' --interface 192.0.2.2 "
              f"-H 'X-Forwarded-For: 100.64.0.2' {proxy}/health) = 403",
              f"curl -fsS --interface 100.64.0.2 -H 'Content-Type: application/x-protobuf' "
              f"--data-binary @/dev/null {proxy}{ingest}",
          )
          for path in blocked:
              machine.succeed(f"test $(curl -sS -o /dev/null -w '%{{http_code}}' -X POST {proxy}{path}) = 404")

      machine.wait_until_succeeds("curl -fsS http://127.0.0.1:12345/-/ready")
      machine.succeed("test $(stat -c '%a:%G' /var/log/audit) = 750:alloy-audit")

      def check_shipped(command, key):
          machine.wait_until_succeeds(
              f"{command}; curl -fsSG -H 'AccountID: 1' http://127.0.0.1:9428/select/logsql/query "
              f"--data-urlencode 'query=_time:5m {{host=\"machine\",source=\"audit\",audit_key=\"{key}\"}}' "
              "| jq -es 'length > 0'"
          )

      check_shipped("touch /etc/cron.d/before-rotation", "persistence")
      machine.succeed("systemctl start auditd-rotate.service")
      machine.wait_until_succeeds("test -s /var/log/audit/audit.log.1")
      machine.succeed("test $(stat -c '%a:%G' /var/log/audit/audit.log) = 640:alloy-audit")
      check_shipped("runuser -u auditee -- touch /home/auditee/.ssh/after-rotation", "ssh")
      machine.succeed(
          "set -o pipefail; curl -fsSG -H 'AccountID: 1' http://127.0.0.1:18080/select/logsql/query "
          "--data-urlencode 'query=_time:5m source:audit' | jq -es 'length == 0'"
      )
      machine.fail("curl -fsSG http://127.0.0.1:19428/select/logsql/query --data-urlencode 'query=source:audit'")
      machine.succeed(
          "set -o pipefail; jq -cn --arg ts \"$(date +%s%N)\" "
          "'{streams:[{stream:{source:\"public-test\"},values:[[$ts,\"public ingestion\"]]}]}' "
          "| curl -fsS -H 'Content-Type: application/json' "
          "--data-binary @- http://127.0.0.1:9428/insert/loki/api/v1/push"
      )
      machine.wait_until_succeeds(
          "curl -fsSG -H 'X-Scope-OrgID: 1:0' http://127.0.0.1:18080/select/logsql/query "
          "--data-urlencode 'query=_time:5m source:public-test' | jq -es 'length == 1'"
      )
    '';
  };

  checks.load-rules = pkgs.testers.runNixOSTest {
    name = "auditd-baseline";
    nodes.machine = {
      imports = [fixture ../default.nix override];
      modules.auditd.enable = true;
    };
    testScript = ''
      machine.wait_for_unit("audit-rules-nixos.service")
      machine.wait_for_unit("auditd.service")
      machine.succeed("auditctl -s | grep -E '^backlog_limit +4096$'")
      machine.succeed("auditctl -l | grep -F extra_reboot")
      machine.succeed("runuser -u auditee -- touch /home/auditee/.ssh/authorized_keys")
      machine.wait_until_succeeds("ausearch -k ssh -f /home/auditee/.ssh/authorized_keys")
      machine.succeed("sudo true", "su -s /bin/sh auditee -c true", "touch /etc/cron.d/audit-test")
      machine.wait_until_succeeds("ausearch -k privilege_exec -c sudo")
      machine.wait_until_succeeds("ausearch -k privilege_exec -c su")
      machine.wait_until_succeeds("ausearch -k persistence -f /etc/cron.d/audit-test")
      machine.succeed("touch /tmp/setuid-test && chmod u+s /tmp/setuid-test")
      machine.wait_until_succeeds("ausearch -k setuid_mode -f /tmp/setuid-test")
      machine.succeed("systemctl start auditd-rotate.service")
      machine.wait_until_succeeds("test -s /var/log/audit/audit.log.1")
    '';
  };
}
