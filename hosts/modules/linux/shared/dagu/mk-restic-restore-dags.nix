{
  pkgs,
  name,
  displayName,
  repository,
  envFile,
  validateSchedule,
  validateLines,
  discordEnvFile ? "/var/lib/dagu/discord.env",
  cacheDir ? "/var/lib/dagu/cache/restic/${name}",
  validateDir ? "/var/lib/dagu/cache/restore-test/${name}",
  defaultRestoreDir ? "/var/lib/dagu/restores/${name}",
  timeoutSec ? 3600,
}: let
  validateScript = builtins.concatStringsSep "\n          " validateLines;
in {
  "validate-restore-${name}" = pkgs.writeText "validate-restore-${name}.yaml" ''
    description: "Non-destructive Restic restore validation drill for ${displayName}"
    shell: ${pkgs.bash}/bin/bash
    schedule: "${validateSchedule}"
    max_active_runs: 1
    dotenv:
      - ${envFile}
      - ${discordEnvFile}
    params:
      - SNAPSHOT_ID: "latest"
    env:
      - RESTIC_REPOSITORY: "${repository}"
      - RESTIC_CACHE_DIR: "${cacheDir}"
      - VALIDATE_DIR: "${validateDir}"

    steps:
      - name: prepare_workspace
        run: |
          set -euo pipefail
          rm -rf "$VALIDATE_DIR"
          mkdir -p "$VALIDATE_DIR" "${cacheDir}"

      - name: restore_snapshot
        depends:
          - prepare_workspace
        timeout_sec: ${toString timeoutSec}
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          ${pkgs.restic}/bin/restic restore "''${SNAPSHOT_ID}" --target "$VALIDATE_DIR"

      - name: verify_restored_files
        depends:
          - restore_snapshot
        timeout_sec: 600
        run: |
          set -euo pipefail
          ${validateScript}

    handler_on:
      failure:
        run: |
          if [ -n "''${DISCORD_WEBHOOK:-}" ]; then
            PAYLOAD=$(${pkgs.nushell}/bin/nu -c '{content: "**Restore Validation Failed on `falcon` (`${displayName}`)**\n- **Dagu:** https://dagu.kube-stack.org"} | to json --raw')
            ${pkgs.curl}/bin/curl -sfS -X POST -H 'Content-Type: application/json' -d "$PAYLOAD" "$DISCORD_WEBHOOK"
          fi
      exit:
        run: |
          rm -rf "${validateDir}"
  '';

  "restore-${name}" = pkgs.writeText "restore-${name}.yaml" ''
    description: "On-demand Restic restore for ${displayName} into a staging directory"
    shell: ${pkgs.bash}/bin/bash
    max_active_runs: 1
    dotenv:
      - ${envFile}
      - ${discordEnvFile}
    params:
      - SNAPSHOT_ID: "latest"
      - TARGET_DIR: "${defaultRestoreDir}"
    env:
      - RESTIC_REPOSITORY: "${repository}"
      - RESTIC_CACHE_DIR: "${cacheDir}"

    steps:
      - name: list_snapshots
        timeout_sec: 300
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          mkdir -p "${cacheDir}"
          ${pkgs.restic}/bin/restic snapshots --latest 5

      - name: prepare_target
        depends:
          - list_snapshots
        run: |
          set -euo pipefail
          if [ -z "''${TARGET_DIR}" ] || [ "''${TARGET_DIR}" = "/" ]; then
            echo "Refusing unsafe TARGET_DIR: ''${TARGET_DIR}" >&2
            exit 1
          fi
          mkdir -p "''${TARGET_DIR}"
          if [ -n "$(${pkgs.findutils}/bin/find "''${TARGET_DIR}" -mindepth 1 -maxdepth 1 2>/dev/null)" ]; then
            echo "TARGET_DIR is not empty: ''${TARGET_DIR}. Choose a new directory or clear it first." >&2
            exit 1
          fi

      - name: restore_snapshot
        depends:
          - prepare_target
        timeout_sec: ${toString timeoutSec}
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          ${pkgs.restic}/bin/restic restore "''${SNAPSHOT_ID}" --target "''${TARGET_DIR}"
          ${pkgs.findutils}/bin/find "''${TARGET_DIR}" -maxdepth 4 -ls

    handler_on:
      failure:
        run: |
          if [ -n "''${DISCORD_WEBHOOK:-}" ]; then
            PAYLOAD=$(${pkgs.nushell}/bin/nu -c '{content: "**Restore Failed on `falcon` (`${displayName}`)**\n- **Dagu:** https://dagu.kube-stack.org"} | to json --raw')
            ${pkgs.curl}/bin/curl -sfS -X POST -H 'Content-Type: application/json' -d "$PAYLOAD" "$DISCORD_WEBHOOK"
          fi
  '';
}
