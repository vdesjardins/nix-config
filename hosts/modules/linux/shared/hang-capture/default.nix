{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.hangCapture;

  saveDevcoredump = pkgs.writeShellApplication {
    name = "save-amdgpu-devcoredump";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
    ];
    text = builtins.readFile ./save-devcoredump.sh;
  };
in {
  options.modules.hangCapture = {
    enable = lib.mkEnableOption "kernel lockup capture, hardware watchdog, and persistent amdgpu devcoredumps";

    watchdogRuntimeSec = lib.mkOption {
      type = lib.types.str;
      default = "60s";
      description = "Systemd hardware runtime watchdog timeout so hard deadlocks reboot automatically.";
    };

    watchdogRebootSec = lib.mkOption {
      type = lib.types.str;
      default = "10min";
      description = "Systemd hardware watchdog timeout during reboot/shutdown.";
    };

    pstoreKmsgBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 65536;
      description = "Maximum kernel log bytes written to pstore on panic or oops.";
    };

    devcoredumpDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/amdgpu-devcoredump";
      description = "Directory where amdgpu devcoredump payloads are persisted.";
    };

    devcoredumpKeepCount = lib.mkOption {
      type = lib.types.ints.positive;
      default = 20;
      description = "Maximum number of persisted amdgpu devcoredump files to retain.";
    };
  };

  config = lib.mkIf cfg.enable {
    boot = {
      kernelParams = [
        "efi_pstore.pstore_disable=0"
        "pstore.kmsg_bytes=${toString cfg.pstoreKmsgBytes}"
      ];

      # Turn soft/hard lockups and hung kernel tasks into panics so efi_pstore
      # captures the tail of dmesg and the host reboots instead of staying wedged.
      kernel.sysctl = {
        "kernel.panic" = lib.mkDefault 10;
        "kernel.panic_on_oops" = lib.mkDefault 1;
        "kernel.softlockup_panic" = lib.mkDefault 1;
        "kernel.hardlockup_panic" = lib.mkDefault 1;
        "kernel.hung_task_panic" = lib.mkDefault 1;
        "kernel.hung_task_timeout_secs" = lib.mkDefault 120;
      };
    };

    systemd = {
      settings.Manager = {
        RuntimeWatchdogSec = cfg.watchdogRuntimeSec;
        RebootWatchdogSec = cfg.watchdogRebootSec;
      };

      tmpfiles.rules = [
        "d ${cfg.devcoredumpDir} 0750 root root 30d -"
      ];

      services."amdgpu-devcoredump@" = {
        description = "Persist amdgpu devcoredump for %i";
        serviceConfig = {
          Type = "oneshot";
          Environment = [
            "DEVCOREDUMP_OUTPUT_DIR=${cfg.devcoredumpDir}"
            "DEVCOREDUMP_KEEP_COUNT=${toString cfg.devcoredumpKeepCount}"
          ];
          ExecStart = "${lib.getExe saveDevcoredump} %i";
        };
      };
    };

    services.udev.extraRules = ''
      SUBSYSTEM=="devcoredump", ACTION=="add", KERNEL=="devcd*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="amdgpu-devcoredump@%k.service"
    '';
  };
}
