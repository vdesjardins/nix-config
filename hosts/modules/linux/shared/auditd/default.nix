{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.auditd;
  shipping = cfg.shipTo != null;
  auditGroup = "alloy-audit";
  inherit (lib) mkEnableOption mkIf mkOption types;

  arches = ["b64"] ++ lib.optional pkgs.stdenv.hostPlatform.isx86_64 "b32";
  eachArch = rules: lib.concatMap (arch: map (rule: "-a always,exit -F arch=${arch} ${rule}") rules) arches;
  watch = field: key: paths: map (path: "-F ${field}=${path} -F perm=wa -k ${key}") paths;

  sshUsers = lib.filterAttrs (name: user: name == "root" || (user.isNormalUser && user.createHome)) config.users.users;
  sshDirs = lib.mapAttrsToList (_: user: "${user.home}/.ssh") sshUsers;
  cronEnabled = config.services.cron.enable;
  privilegePrograms =
    lib.filterAttrs (name: wrapper:
      builtins.elem name ["sudo" "sudoedit" "su"] && wrapper.enable)
    config.security.wrappers;

  rules = eachArch (
    watch "path" "identity" ["/etc/passwd" "/etc/group" "/etc/shadow" "/etc/gshadow" "/etc/sudoers"]
    ++ watch "dir" "ssh" (lib.optional config.services.openssh.enable "/etc/ssh" ++ sshDirs)
    ++ watch "dir" "persistence" (["/etc/systemd" "/run/systemd/system" "/etc/cron.d"] ++ lib.optional cronEnabled "/var/cron")
    ++ watch "path" "persistence" ["/etc/crontab"]
    ++ watch "dir" "audit_config" ["/etc/audit"]
    ++ lib.optionals config.security.enableWrappers (lib.mapAttrsToList (_: wrapper: "-F path=${wrapper.source} -F perm=x -k privilege_exec") privilegePrograms)
    ++ [
      "-S ${lib.optionalString pkgs.stdenv.hostPlatform.isx86_64 "chmod,"}fchmod -F a1&04000 -k setuid_mode"
      "-S fchmodat,fchmodat2 -F a2&04000 -k setuid_mode"
      "-S init_module,finit_module,delete_module -k kernel_module"
      "-S ptrace -k ptrace"
    ]
  );
in {
  imports = [../alloy/options.nix];

  options.modules.auditd = {
    enable = mkEnableOption "the baseline Linux audit policy";

    shipTo = mkOption {
      type = types.nullOr types.nonEmptyStr;
      default = null;
      description = "Private VictoriaLogs Loki push URL, or null to keep audit records local.";
    };

    extraRules = mkOption {
      type = types.listOf (types.strMatching "[^\n\r]+");
      default = [];
      description = "Additional single-line auditctl rules appended after the baseline.";
    };

    backlogLimit = mkOption {
      type = types.ints.positive;
      default = 8192;
      description = "Maximum number of outstanding kernel audit buffers.";
    };

    rotation = {
      maxFileSizeMiB = mkOption {
        type = types.ints.positive;
        default = 16;
        description = "Audit log size in MiB that triggers rotation before the next scheduled rotation.";
      };

      files = mkOption {
        type = types.ints.between 2 999;
        default = 7;
        description = "Number of audit log files to keep, including the active file. Size-triggered rotations can shorten the retention window.";
      };

      calendar = mkOption {
        type = types.nonEmptyStr;
        default = "daily";
        description = "Systemd calendar expression for scheduled audit log rotation.";
      };
    };
  };

  config = mkIf cfg.enable {
    services.alloy.extraConfigFiles.audit = mkIf shipping (pkgs.writeText "audit.alloy" (
      builtins.replaceStrings
      ["AUDIT_HOST" "AUDIT_PUSH_URL"]
      (map builtins.toJSON [config.networking.hostName cfg.shipTo])
      (builtins.readFile ./audit.alloy)
    ));

    users.groups.${auditGroup} = mkIf (shipping && config.services.alloy.enable) {};

    systemd.services.alloy = mkIf (shipping && config.services.alloy.enable) {
      wants = ["auditd.service"];
      after = ["auditd.service"];
      serviceConfig.SupplementaryGroups = [auditGroup];
    };

    security.audit = {
      enable = true;
      inherit (cfg) backlogLimit;
      rules = rules ++ cfg.extraRules;
    };

    security.auditd = {
      enable = true;
      settings = {
        log_file = "/var/log/audit/audit.log";
        log_group = mkIf (shipping && config.services.alloy.enable) auditGroup;
        max_log_file = cfg.rotation.maxFileSizeMiB;
        max_log_file_action = "rotate";
        num_logs = cfg.rotation.files;
        space_left_action = "syslog";
        admin_space_left_action = "syslog";
        disk_full_action = "suspend";
      };
    };

    systemd = {
      # Directory rules require existing targets. Do not reset existing permissions.
      tmpfiles.rules =
        ["d /etc/cron.d :0755 :root :root - -"]
        ++ lib.mapAttrsToList (_: user: "d ${user.home}/.ssh :0700 :${user.name} :${user.group} - -") sshUsers
        ++ lib.optional cronEnabled "d /var/cron :0710 :root :root - -";

      services = {
        audit-rules-nixos = {
          after = ["systemd-tmpfiles-setup.service" "systemd-tmpfiles-resetup.service"];
          unitConfig.RequiresMountsFor = sshDirs ++ lib.optional cronEnabled "/var/cron";
        };

        auditd-rotate = {
          description = "Rotate the local audit log";
          after = ["auditd.service"];
          requisite = ["auditd.service"];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe' config.security.auditd.package "auditctl"} --signal rotate";
          };
        };
      };

      timers.auditd-rotate = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = cfg.rotation.calendar;
          Persistent = true;
        };
      };
    };
  };
}
