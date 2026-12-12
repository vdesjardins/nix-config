{
  pkgs,
  config,
  lib,
  options,
  ...
}: let
  inherit (config.networking) hostName;
  hasDagu = options ? services && options.services ? dagu;
  daguEnabled = hasDagu && config.services.dagu.enable;
  mkResticBackupDag = import ./dagu/mk-restic-backup-dag.nix;
  mkResticRestoreDags = import ./dagu/mk-restic-restore-dags.nix;
  backupEnvOwner =
    if daguEnabled
    then "admin:users"
    else "root:root";
in {
  config = lib.mkMerge [
    {
      services.nginx = {
        enable = true;

        virtualHosts."omada.kube-stack.org" = {
          forceSSL = true;
          enableACME = true;
          acmeRoot = null;

          locations."/" = {
            proxyPass = "https://localhost:8043";
          };
        };
      };

      virtualisation.oci-containers = {
        containers = {
          omada = {
            # renovate: datasource=docker depName=mbentley/omada-controller
            image = "mbentley/omada-controller:6.3.0.112";
            volumes = [
              "/data/omada/data:/opt/tplink/EAPController/data"
              "/data/omada/logs:/opt/tplink/EAPController/logs"
            ];

            extraOptions = [
              "--stop-timeout=60"
              "--ulimit=nofile=4096:8192"
            ];

            ports = [
              "8088:8088"
              "8043:8043"
              "8843:8843"
              "27001:27001/udp"
              "29810:29810/udp"
              "29811-29816:29811-29816"
            ];

            environment = {
              MANAGE_HTTP_PORT = "8088";
              MANAGE_HTTPS_PORT = "8043";
              PORTAL_HTTP_PORT = "8088";
              PORTAL_HTTPS_PORT = "8843";
              PGID = "508";
              PORT_ADOPT_V1 = "29812";
              PORT_APP_DISCOVERY = "27001";
              PORT_DISCOVERY = "29810";
              PORT_MANAGER_V1 = "29811";
              PORT_MANAGER_V2 = "29814";
              PORT_TRANSFER_V2 = "29815";
              PORT_RTTY = "29816";
              PORT_DEVICE_MONITOR = "29817";
              PORT_UPGRADE_V1 = "29813";
              PUID = "508";
              SHOW_SERVER_LOGS = "true";
              SHOW_MONGODB_LOGS = "false";
              SSL_CERT_NAME = "tls.crt";
              SSL_KEY_NAME = "tls.key";
              TZ = "Etc/UTC";
            };
          };
        };
      };

      systemd.timers.restart-omada = {
        timerConfig = {
          Unit = "restart-omada.service";
          OnCalendar = "Mon 03:00";
        };
        wantedBy = ["timers.target"];
      };

      systemd.services.restart-omada = {
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl try-restart podman-omada.service";
        };
      };

      services.restic.backups.omada = lib.mkIf (!daguEnabled) {
        initialize = true;

        repository = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/omada";

        user = "root";

        paths = [
          "/data/omada/data/autobackup"
        ];

        timerConfig = {
          OnCalendar = "01:00";
          RandomizedDelaySec = "1h";
        };

        # HACK: use passage instead of supplying a password file
        passwordFile = "";

        environmentFile = "/var/backups/omada/env";

        pruneOpts = [
          "--keep-daily 3"
          "--keep-weekly 3"
          "--keep-monthly 3"
        ];
      };

      system.activationScripts.backups-home-server-omada.text =
        # bash
        ''
          mkdir -p /var/backups/omada
          chown ${backupEnvOwner} /var/backups/omada
          chmod 700 /var/backups/omada

          cat << EOF > /var/backups/omada/env
          AWS_ACCESS_KEY_ID="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/omada/b2.key-id)"
          AWS_SECRET_ACCESS_KEY="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/omada/b2.key)"
          RESTIC_PASSWORD="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/omada/restic)"
          HEALTHCHECKS_URL="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/omada/healthchecks-url 2>/dev/null || true)"
          EOF
          chown ${backupEnvOwner} /var/backups/omada/env
          chmod 600 /var/backups/omada/env
        '';
    }
    (lib.optionalAttrs hasDagu {
      services.dagu = lib.mkIf config.services.dagu.enable {
        extraPath = with pkgs; [
          findutils
          restic
        ];
        dags =
          {
            backup-omada = mkResticBackupDag {
              inherit pkgs;
              name = "omada";
              displayName = "Omada Controller";
              repository = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/omada";
              paths = ["/data/omada/data/autobackup"];
              schedule = "20 1 * * *";
              envFile = "/var/backups/omada/env";
            };
          }
          // mkResticRestoreDags {
            inherit pkgs;
            name = "omada";
            displayName = "Omada Controller";
            repository = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/omada";
            envFile = "/var/backups/omada/env";
            validateSchedule = "50 3 * * 0";
            validateLines = [
              ''mapfile -t files < <(${pkgs.findutils}/bin/find "$VALIDATE_DIR" -type f -size +0c | sort)''
              ''if [ "''${#files[@]}" -eq 0 ]; then''
              ''echo "No non-empty Omada autobackup files found in restored snapshot" >&2''
              ''exit 1''
              ''fi''
              ''echo "Verified ''${#files[@]} non-empty restored file(s); latest: ''${files[-1]}"''
            ];
          };
      };
    })
  ];
}
