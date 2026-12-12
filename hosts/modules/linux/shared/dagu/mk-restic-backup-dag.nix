{
  pkgs,
  name,
  displayName,
  repository,
  paths,
  schedule,
  envFile,
  discordEnvFile ? "/var/lib/dagu/discord.env",
  cacheDir ? "/var/lib/dagu/cache/restic/${name}",
  keepDaily ? 3,
  keepWeekly ? 3,
  keepMonthly ? 3,
  timeoutSec ? 3600,
}: let
  quotedPaths = builtins.concatStringsSep " " (map (p: ''"${p}"'') paths);
in
  pkgs.writeText "backup-${name}.yaml" ''
    description: "Restic backup for ${displayName} to Backblaze B2"
    shell: ${pkgs.bash}/bin/bash
    schedule: "${schedule}"
    max_active_runs: 1
    dotenv:
      - ${envFile}
      - ${discordEnvFile}
    env:
      - RESTIC_REPOSITORY: "${repository}"
      - RESTIC_CACHE_DIR: "${cacheDir}"

    steps:
      - name: check_sources
        run: |
          set -euo pipefail
          mkdir -p "${cacheDir}"
          for path in ${quotedPaths}; do
            if [ ! -d "$path" ] || [ ! -r "$path" ]; then
              echo "Backup path is missing or unreadable: $path" >&2
              exit 1
            fi
          done

      - name: init_repo
        depends:
          - check_sources
        timeout_sec: 300
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          if ! ${pkgs.restic}/bin/restic cat config >/dev/null 2>&1; then
            ${pkgs.restic}/bin/restic init
          fi

      - name: backup
        depends:
          - init_repo
        timeout_sec: ${toString timeoutSec}
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          ${pkgs.restic}/bin/restic backup ${quotedPaths}

      - name: prune
        depends:
          - backup
        timeout_sec: ${toString timeoutSec}
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          ${pkgs.restic}/bin/restic forget --prune \
            --keep-daily ${toString keepDaily} \
            --keep-weekly ${toString keepWeekly} \
            --keep-monthly ${toString keepMonthly}

      - name: check_repo
        depends:
          - prune
        timeout_sec: ${toString timeoutSec}
        retry_policy:
          limit: 2
          interval_sec: 60
        run: |
          set -euo pipefail
          ${pkgs.restic}/bin/restic check

    handler_on:
      init:
        run: |
          if [ -n "''${HEALTHCHECKS_URL:-}" ]; then
            ${pkgs.curl}/bin/curl -fsS -m 10 --retry 3 "''${HEALTHCHECKS_URL%/}/start" >/dev/null || true
          fi
      success:
        run: |
          if [ -n "''${HEALTHCHECKS_URL:-}" ]; then
            ${pkgs.curl}/bin/curl -fsS -m 10 --retry 3 "''${HEALTHCHECKS_URL%/}" >/dev/null || true
          fi
      failure:
        run: |
          if [ -n "''${HEALTHCHECKS_URL:-}" ]; then
            ${pkgs.curl}/bin/curl -fsS -m 10 --retry 3 "''${HEALTHCHECKS_URL%/}/fail" >/dev/null || true
          fi
          if [ -n "''${DISCORD_WEBHOOK:-}" ]; then
            PAYLOAD=$(${pkgs.nushell}/bin/nu -c '{content: "**Backup Failed on `falcon` (`${displayName}`)**\n- **Dagu:** https://dagu.kube-stack.org"} | to json --raw')
            ${pkgs.curl}/bin/curl -sfS -X POST -H 'Content-Type: application/json' -d "$PAYLOAD" "$DISCORD_WEBHOOK"
          fi
  ''
