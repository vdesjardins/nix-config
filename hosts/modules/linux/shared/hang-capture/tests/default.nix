{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = enabled:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../default.nix
        {
          system.stateVersion = "24.11";
          fileSystems."/" = {
            device = "/dev/null";
            fsType = "ext4";
          };
          boot.loader.grub.enable = false;
          modules.hangCapture.enable = enabled;
        }
      ];
    }).config;

  disabledCfg = evalHost false;
  enabledCfg = evalHost true;

  saveDevcoredump = pkgs.writeShellApplication {
    name = "save-amdgpu-devcoredump";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
    ];
    text = builtins.readFile ../save-devcoredump.sh;
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-no-service = !(disabledCfg.systemd.services ? "amdgpu-devcoredump@");
    disabled-leaves-no-udev-rule = !(lib.hasInfix "amdgpu-devcoredump@" disabledCfg.services.udev.extraRules);
    disabled-leaves-no-watchdog = !(disabledCfg.systemd.settings.Manager ? RuntimeWatchdogSec);
    disabled-leaves-no-lockup-sysctl = !(disabledCfg.boot.kernel.sysctl ? "kernel.hardlockup_panic");

    enabled-configures-watchdog =
      enabledCfg.systemd.settings.Manager.RuntimeWatchdogSec
      == "60s"
      && enabledCfg.systemd.settings.Manager.RebootWatchdogSec == "10min";
    enabled-configures-lockup-panics =
      enabledCfg.boot.kernel.sysctl."kernel.softlockup_panic"
      == 1
      && enabledCfg.boot.kernel.sysctl."kernel.hardlockup_panic" == 1
      && enabledCfg.boot.kernel.sysctl."kernel.hung_task_panic" == 1;
    enabled-configures-pstore-params =
      builtins.elem "efi_pstore.pstore_disable=0" enabledCfg.boot.kernelParams
      && builtins.elem "pstore.kmsg_bytes=65536" enabledCfg.boot.kernelParams;
    enabled-configures-devcoredump-capture =
      enabledCfg.systemd.services ? "amdgpu-devcoredump@"
      && lib.hasInfix "amdgpu-devcoredump@%k.service" enabledCfg.services.udev.extraRules
      && builtins.any (r: lib.hasInfix "/var/lib/amdgpu-devcoredump" r) enabledCfg.systemd.tmpfiles.rules;
  };

  checks.save-devcoredump-runtime = pkgs.runCommand "test-save-amdgpu-devcoredump" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    sysfs="$work/sysfs"
    out_dir="$work/dumps"
    drivers="$work/drivers"
    mkdir -p "$drivers/amdgpu" "$drivers/iwlwifi" "$out_dir"

    # Case 1: amdgpu devcoredump is persisted and slot is cleared.
    mkdir -p "$sysfs/devcd1/failing_device"
    ln -s "$drivers/amdgpu" "$sysfs/devcd1/failing_device/driver"
    printf 'AMDGPU-DUMP-PAYLOAD\n' > "$sysfs/devcd1/data"

    DEVCOREDUMP_SYSFS_ROOT="$sysfs" \
    DEVCOREDUMP_OUTPUT_DIR="$out_dir" \
    DEVCOREDUMP_KEEP_COUNT=2 \
      "${lib.getExe saveDevcoredump}" devcd1

    saved="$(find "$out_dir" -maxdepth 1 -type f -name '*-devcd1.bin')"
    test -n "$saved"
    grep -qx 'AMDGPU-DUMP-PAYLOAD' "$saved"
    grep -qx '1' "$sysfs/devcd1/data"

    # Case 2: non-amdgpu devcoredump is ignored and untouched.
    mkdir -p "$sysfs/devcd2/failing_device"
    ln -s "$drivers/iwlwifi" "$sysfs/devcd2/failing_device/driver"
    printf 'WIFI-DUMP\n' > "$sysfs/devcd2/data"

    DEVCOREDUMP_SYSFS_ROOT="$sysfs" \
    DEVCOREDUMP_OUTPUT_DIR="$out_dir" \
    DEVCOREDUMP_KEEP_COUNT=2 \
      "${lib.getExe saveDevcoredump}" devcd2

    test -z "$(find "$out_dir" -maxdepth 1 -type f -name '*-devcd2.bin')"
    grep -qx 'WIFI-DUMP' "$sysfs/devcd2/data"

    # Case 3: retention prunes oldest dumps when exceeding keep count.
    touch "$out_dir/20200101T000000Z-devcd0.bin"
    touch "$out_dir/20200102T000000Z-devcd0.bin"
    mkdir -p "$sysfs/devcd3/failing_device"
    ln -s "$drivers/amdgpu" "$sysfs/devcd3/failing_device/driver"
    printf 'THIRD-DUMP\n' > "$sysfs/devcd3/data"

    DEVCOREDUMP_SYSFS_ROOT="$sysfs" \
    DEVCOREDUMP_OUTPUT_DIR="$out_dir" \
    DEVCOREDUMP_KEEP_COUNT=2 \
      "${lib.getExe saveDevcoredump}" devcd3

    count="$(find "$out_dir" -maxdepth 1 -type f -name '*.bin' | wc -l)"
    test "$count" -eq 2
    test ! -e "$out_dir/20200101T000000Z-devcd0.bin"

    # Case 4: missing data file exits cleanly.
    DEVCOREDUMP_SYSFS_ROOT="$sysfs" \
    DEVCOREDUMP_OUTPUT_DIR="$out_dir" \
      "${lib.getExe saveDevcoredump}" devcd999

    touch "$out"
  '';
}
