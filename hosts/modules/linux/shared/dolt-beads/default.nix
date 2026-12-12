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
            dolt-beads-backup = ./backup.yaml;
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
