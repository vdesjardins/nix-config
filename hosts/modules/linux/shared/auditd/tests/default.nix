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
