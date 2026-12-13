{
  config,
  lib,
  options,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;
  hasDagu = options ? services && options.services ? dagu;
  mkResticRestoreDags = import ../dagu/mk-restic-restore-dags.nix;
  doltPort = 3307;
  doltDataDir = "/var/lib/dolt-beads";
  backupDir = "/var/backups/dolt-beads";
  backupEnvFile = "${backupDir}/env";
  resticCacheDir = "/var/lib/dagu/cache/restic/dolt-beads";

  backupDag = pkgs.writeText "dolt-beads-backup.yaml" ''
    description: "Backup Dolt Beads databases to local snapshots and Backblaze B2 via Restic"
    shell: ${pkgs.bash}/bin/bash
    schedule: "0 3 * * *"
    max_active_runs: 1
    dotenv:
      - /var/lib/dagu/env
      - ${backupEnvFile}
    env:
      - RESTIC_CACHE_DIR: "${resticCacheDir}"

    steps:
      - name: snapshot_databases
        run: |
          set -euo pipefail
          TS_IP="$(${pkgs.tailscale}/bin/tailscale ip -4 | ${pkgs.coreutils}/bin/head -n1)"
          SNAPSHOT_ROOT="${backupDir}/snapshots"
          DOLT_ARGS=(--host "$TS_IP" --port ${toString doltPort} --user root --password "" --no-tls)

          RAW_DBS="$(${pkgs.dolt}/bin/dolt "''${DOLT_ARGS[@]}" sql -r csv -q "SHOW DATABASES;")"
          DBS="$(printf '%s\n' "$RAW_DBS" | ${pkgs.coreutils}/bin/tail -n +2 | ${pkgs.gnugrep}/bin/grep -Ev '^(information_schema|mysql|performance_schema|sys|dolt_cluster)$' || true)"

          if [ -z "$DBS" ]; then
            echo "No user Dolt databases found to back up."
            exit 0
          fi

          for db in $DBS; do
            echo "Syncing Dolt backup for database: $db"
            ${pkgs.dolt}/bin/dolt "''${DOLT_ARGS[@]}" sql -q "USE \`''${db}\`; CALL dolt_backup('sync-url', 'file://''${SNAPSHOT_ROOT}/''${db}');"
          done

          /run/wrappers/bin/sudo -n -u dolt-beads ${pkgs.coreutils}/bin/chmod -R g+rX "$SNAPSHOT_ROOT"

      - name: restic_backup_b2
        depends:
          - snapshot_databases
        run: |
          set -euo pipefail
          if [ -z "''${AWS_ACCESS_KEY_ID:-}" ] || [ -z "''${AWS_SECRET_ACCESS_KEY:-}" ] || [ -z "''${RESTIC_PASSWORD:-}" ]; then
            echo "Missing Backblaze B2 / restic credentials in ${backupEnvFile}" >&2
            exit 1
          fi

          mkdir -p "$RESTIC_CACHE_DIR"
          if ! ${pkgs.restic}/bin/restic cat config >/dev/null 2>&1; then
            ${pkgs.restic}/bin/restic init
          fi

          ${pkgs.restic}/bin/restic backup ${backupDir}/snapshots --tag dolt-beads
          ${pkgs.restic}/bin/restic forget \
            --tag dolt-beads \
            --keep-daily 7 \
            --keep-weekly 4 \
            --keep-monthly 3 \
            --prune

      - name: dolt_gc
        depends:
          - restic_backup_b2
        run: |
          set -euo pipefail
          # Run Dolt GC on Sundays to keep disk and RAM compact.
          if [ "$(${pkgs.coreutils}/bin/date +%u)" -ne 7 ]; then
            echo "Skipping weekly Dolt GC (today is not Sunday)."
            exit 0
          fi

          TS_IP="$(${pkgs.tailscale}/bin/tailscale ip -4 | ${pkgs.coreutils}/bin/head -n1)"
          DOLT_ARGS=(--host "$TS_IP" --port ${toString doltPort} --user root --password "" --no-tls)
          RAW_DBS="$(${pkgs.dolt}/bin/dolt "''${DOLT_ARGS[@]}" sql -r csv -q "SHOW DATABASES;")"
          DBS="$(printf '%s\n' "$RAW_DBS" | ${pkgs.coreutils}/bin/tail -n +2 | ${pkgs.gnugrep}/bin/grep -Ev '^(information_schema|mysql|performance_schema|sys|dolt_cluster)$' || true)"

          for db in $DBS; do
            echo "Running dolt_gc() on database: $db"
            ${pkgs.dolt}/bin/dolt "''${DOLT_ARGS[@]}" sql -q "USE \`''${db}\`; CALL dolt_gc();"
          done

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
            PAYLOAD=$(${pkgs.nushell}/bin/nu -c '{content: "**Dolt Beads Backup Failed on `falcon`**\n- **Dagu:** https://dagu.kube-stack.org"} | to json --raw')
            ${pkgs.curl}/bin/curl -sfS -X POST -H 'Content-Type: application/json' -d "$PAYLOAD" "$DISCORD_WEBHOOK"
          fi
  '';

  startScript = pkgs.writeShellScript "dolt-beads-start" ''
    set -euo pipefail

    # Wait briefly for tailscale0 to have an IPv4 address so Dolt only binds on the tailnet.
    TS_IP=""
    for _ in $(seq 1 30); do
      TS_IP="$(${pkgs.tailscale}/bin/tailscale ip -4 2>/dev/null | head -n1 || true)"
      if [ -n "$TS_IP" ]; then
        break
      fi
      sleep 1
    done

    if [ -z "$TS_IP" ]; then
      echo "dolt-beads: failed to resolve Tailscale IPv4 address" >&2
      exit 1
    fi

    exec ${pkgs.dolt}/bin/dolt sql-server \
      --host "$TS_IP" \
      --port ${toString doltPort} \
      --data-dir ${doltDataDir} \
      --loglevel warning
  '';
in {
  config = lib.mkMerge [
    {
      users.users.dolt-beads = {
        isSystemUser = true;
        group = "dolt-beads";
        home = doltDataDir;
      };
      users.groups.dolt-beads = {};

      security.sudo.extraRules = [
        {
          users = ["admin"];
          runAs = "dolt-beads";
          commands = [
            {
              command = "${pkgs.coreutils}/bin/chmod -R g+rX ${backupDir}/snapshots";
              options = ["NOPASSWD"];
            }
          ];
        }
      ];

      systemd.tmpfiles.rules = [
        "d ${backupDir} 0750 dolt-beads users -"
        "d ${backupDir}/snapshots 0750 dolt-beads users -"
      ];

      system.activationScripts.backups-dolt-beads = {
        deps = ["users"];
        text =
          # bash
          ''
            export HOME=/root

            mkdir -p ${backupDir}/snapshots
            chown dolt-beads:users ${backupDir} ${backupDir}/snapshots
            chmod 750 ${backupDir} ${backupDir}/snapshots

            AWS_ACCESS_KEY_ID="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/dolt-beads/b2.key-id 2>/dev/null || true)"
            AWS_SECRET_ACCESS_KEY="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/dolt-beads/b2.key 2>/dev/null || true)"
            RESTIC_PASSWORD="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/dolt-beads/restic 2>/dev/null || true)"
            HEALTHCHECKS_URL="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/dolt-beads/healthchecks-url 2>/dev/null || true)"

            cat << EOF > ${backupEnvFile}
            AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID
            AWS_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY
            RESTIC_PASSWORD=$RESTIC_PASSWORD
            RESTIC_REPOSITORY=s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/dolt-beads
            HEALTHCHECKS_URL=$HEALTHCHECKS_URL
            EOF
            chown admin:users ${backupEnvFile}
            chmod 600 ${backupEnvFile}
          '';
      };

      systemd.services.dolt-beads = {
        description = "Shared Dolt SQL server for Beads (Tailscale-only)";
        after = [
          "network-online.target"
          "tailscaled.service"
        ];
        wants = [
          "network-online.target"
          "tailscaled.service"
        ];
        wantedBy = ["multi-user.target"];

        environment = {
          GOMEMLIMIT = "512MiB";
        };

        serviceConfig = {
          Type = "simple";
          User = "dolt-beads";
          Group = "users";
          UMask = "0027";
          StateDirectory = "dolt-beads";
          StateDirectoryMode = "0750";
          WorkingDirectory = doltDataDir;
          ExecStart = startScript;
          Restart = "on-failure";
          RestartSec = "5s";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ReadWritePaths = [
            doltDataDir
            "${backupDir}/snapshots"
          ];
        };
      };
    }
    (lib.optionalAttrs hasDagu {
      services.dagu = lib.mkIf config.services.dagu.enable {
        dags =
          {
            dolt-beads-backup = backupDag;
          }
          // mkResticRestoreDags {
            inherit pkgs;
            name = "dolt-beads";
            displayName = "Dolt Beads";
            repository = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/dolt-beads";
            envFile = backupEnvFile;
            validateSchedule = "10 4 * * 0";
            validateLines = [
              ''SNAPSHOTS_DIR="$VALIDATE_DIR/var/backups/dolt-beads/snapshots"''
              ''if [ ! -d "$SNAPSHOTS_DIR" ]; then''
              ''echo "Restored Dolt snapshots directory not found: $SNAPSHOTS_DIR" >&2''
              ''exit 1''
              ''fi''
              ''mapfile -t db_dirs < <(${pkgs.findutils}/bin/find "$SNAPSHOTS_DIR" -mindepth 1 -maxdepth 1 -type d | sort)''
              ''if [ "''${#db_dirs[@]}" -eq 0 ]; then''
              ''echo "No Dolt database backup directories found in restored snapshot" >&2''
              ''exit 1''
              ''fi''
              ''VERIFY_TMP="$VALIDATE_DIR/dolt-verify"''
              ''mkdir -p "$VERIFY_TMP"''
              ''export HOME="$VERIFY_TMP"''
              ''${pkgs.dolt}/bin/dolt config --global --add user.name "Dagu Restore Validation"''
              ''${pkgs.dolt}/bin/dolt config --global --add user.email "dagu@falcon.local"''
              ''for db_dir in "''${db_dirs[@]}"; do''
              ''db_name="$(basename "$db_dir")"''
              ''echo "Restoring and querying Dolt database: $db_name"''
              ''(cd "$VERIFY_TMP" && ${pkgs.dolt}/bin/dolt backup restore "file://$db_dir" "$db_name" && cd "$db_name" && ${pkgs.dolt}/bin/dolt sql -q "SHOW TABLES;")''
              ''done''
            ];
          };
      };
    })
  ];
}
