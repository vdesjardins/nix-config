{
  config,
  lib,
  options,
  pkgs,
  ...
}: let
  cfg = config.modules.atuinServer;
  inherit (config.networking) hostName;

  hasDagu = options ? services && options.services ? dagu;
  mkResticRestoreDags = import ../dagu/mk-restic-restore-dags.nix;

  dataDir = "/var/lib/atuin";
  dbPath = "${dataDir}/atuin-server.db";
  tsStateDir = "/var/lib/atuin-tailscale";
  tsSocket = "/run/atuin-tailscale/tailscaled.sock";
  tsAuthKeyFile = "${tsStateDir}/auth-key";

  backupDir = "/var/backups/atuin";
  snapshotDir = "${backupDir}/snapshots";
  backupEnvFile = "${backupDir}/env";
  resticCacheDir = "/var/lib/dagu/cache/restic/atuin";

  atuinBackupSnapshot = pkgs.writeShellApplication {
    name = "atuin-backup-snapshot";
    runtimeInputs = with pkgs; [
      coreutils
      sqlite
    ];
    text = ''
      export ATUIN_DB_PATH=${lib.escapeShellArg dbPath}
      export ATUIN_SNAPSHOT_DIR=${lib.escapeShellArg snapshotDir}
      export ATUIN_SNAPSHOT_NAME="atuin-server.db"
      ${builtins.readFile ./atuin-backup-snapshot.sh}
    '';
  };

  atuinVerifyRestore = pkgs.writeShellApplication {
    name = "atuin-verify-restore";
    runtimeInputs = with pkgs; [
      atuin
      coreutils
      curl
      gnugrep
      jq
      python3
      sqlite
    ];
    text = builtins.readFile ./atuin-verify-restore.sh;
  };

  atuinTailscaleServe = pkgs.writeShellApplication {
    name = "atuin-tailscale-serve";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      tailscale
    ];
    text = ''
      export ATUIN_TAILSCALE_SOCKET=${lib.escapeShellArg tsSocket}
      export ATUIN_TAILSCALE_HOSTNAME=${lib.escapeShellArg cfg.tailscale.hostname}
      export ATUIN_TAILSCALE_TAG=${lib.escapeShellArg cfg.tailscale.tag}
      export ATUIN_BACKEND_URL=${lib.escapeShellArg "http://127.0.0.1:${toString cfg.port}"}
      export ATUIN_TAILSCALE_AUTH_KEY_FILE=${lib.escapeShellArg (
        if cfg.tailscale.authKeyPassageEntry != null
        then tsAuthKeyFile
        else ""
      )}
      ${builtins.readFile ./atuin-tailscale-serve.sh}
    '';
  };

  backupDag = pkgs.writeText "backup-atuin.yaml" ''
    description: "Online SQLite backup for Atuin sync server to Backblaze B2 via Restic"
    shell: ${pkgs.bash}/bin/bash
    schedule: "${cfg.backup.schedule}"
    max_active_runs: 1
    dotenv:
      - ${backupEnvFile}
      - /var/lib/dagu/discord.env
    env:
      - RESTIC_REPOSITORY: "${cfg.backup.repository}"
      - RESTIC_CACHE_DIR: "${resticCacheDir}"

    steps:
      - name: snapshot_sqlite
        timeout_sec: 600
        run: |
          set -euo pipefail
          /run/wrappers/bin/sudo -n -u atuin ${lib.getExe atuinBackupSnapshot}

      - name: restic_backup_b2
        depends:
          - snapshot_sqlite
        timeout_sec: 3600
        retry_policy:
          limit: 2
          interval_sec: 60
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

          ${pkgs.restic}/bin/restic backup "${snapshotDir}" --tag atuin
          ${pkgs.restic}/bin/restic forget \
            --tag atuin \
            --keep-daily ${toString cfg.backup.keepDaily} \
            --keep-weekly ${toString cfg.backup.keepWeekly} \
            --keep-monthly ${toString cfg.backup.keepMonthly} \
            --prune

      - name: check_repo
        depends:
          - restic_backup_b2
        timeout_sec: 3600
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
            PAYLOAD=$(${pkgs.nushell}/bin/nu -c '{content: "**Atuin Backup Failed on `falcon`**\n- **Dagu:** https://dagu.kube-stack.org"} | to json --raw')
            ${pkgs.curl}/bin/curl -sfS -X POST -H 'Content-Type: application/json' -d "$PAYLOAD" "$DISCORD_WEBHOOK"
          fi
  '';
in {
  options.modules.atuinServer = {
    enable = lib.mkEnableOption "SQLite-backed Atuin sync server behind a dedicated Tailscale node";

    port = lib.mkOption {
      type = lib.types.port;
      default = 8888;
      description = "Loopback TCP port for the Atuin sync server backend.";
    };

    openRegistration = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow new account registrations. Keep false outside controlled bootstrap.";
    };

    maxHistoryLength = lib.mkOption {
      type = lib.types.int;
      default = 8192;
      description = "Maximum length of each history item stored by the Atuin server.";
    };

    metrics = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Expose Prometheus metrics from atuin-server on loopback for sync latency and error monitoring.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 8889;
        description = "Loopback TCP port for Atuin Prometheus metrics.";
      };
    };

    tailscale = {
      hostname = lib.mkOption {
        type = lib.types.str;
        default = "atuin";
        description = "MagicDNS hostname for the dedicated Tailscale node serving Atuin over HTTPS 443.";
      };

      tag = lib.mkOption {
        type = lib.types.str;
        default = "tag:atuin-server";
        description = "Exclusive Tailscale ACL tag advertised by the dedicated Atuin node.";
      };

      authKeyPassageEntry = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "hosts/${hostName}/atuin/tailscale-auth-key";
        description = "Optional Passage entry for one-time enrollment of the dedicated Tailscale node.";
      };
    };

    backup = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable scheduled online SQLite backups to Backblaze B2 via Restic and restore validation drills.";
      };

      repository = lib.mkOption {
        type = lib.types.str;
        default = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-home-server/backups/atuin";
        description = "Restic repository URL for Atuin SQLite backups.";
      };

      schedule = lib.mkOption {
        type = lib.types.str;
        default = "15 3 * * *";
        description = "Cron schedule for the daily Dagu SQLite backup job.";
      };

      validateSchedule = lib.mkOption {
        type = lib.types.str;
        default = "25 4 * * 0";
        description = "Cron schedule for the weekly non-destructive Dagu restore validation drill.";
      };

      keepDaily = lib.mkOption {
        type = lib.types.int;
        default = 7;
        description = "Number of daily Restic snapshots to retain.";
      };

      keepWeekly = lib.mkOption {
        type = lib.types.int;
        default = 4;
        description = "Number of weekly Restic snapshots to retain.";
      };

      keepMonthly = lib.mkOption {
        type = lib.types.int;
        default = 3;
        description = "Number of monthly Restic snapshots to retain.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = lib.hasPrefix "tag:" cfg.tailscale.tag;
          message = "modules.atuinServer.tailscale.tag must start with 'tag:'.";
        }
        {
          assertion = !cfg.metrics.enable || cfg.metrics.port != cfg.port;
          message = "modules.atuinServer.metrics.port must differ from modules.atuinServer.port.";
        }
      ];

      users = {
        users = {
          atuin = {
            isSystemUser = true;
            group = "atuin";
            home = dataDir;
          };
          atuin-tailscale = {
            isSystemUser = true;
            group = "atuin-tailscale";
            home = tsStateDir;
          };
        };
        groups = {
          atuin = {};
          atuin-tailscale = {};
        };
      };

      services.atuin = {
        enable = true;
        host = "127.0.0.1";
        inherit (cfg) port openRegistration maxHistoryLength;
        openFirewall = false;
        database = {
          createLocally = false;
          uri = "sqlite://${dbPath}";
        };
      };

      systemd.services = {
        # Static user + persistent StateDirectory keep SQLite storage writable across restarts
        # and allow narrow sudo-scoped online snapshots without relaxing DB permissions.
        atuin = {
          serviceConfig = {
            DynamicUser = lib.mkForce false;
            User = "atuin";
            Group = "atuin";
            StateDirectory = "atuin";
            StateDirectoryMode = "0750";
          };
          environment = lib.mkIf cfg.metrics.enable {
            ATUIN_METRICS__ENABLE = "true";
            ATUIN_METRICS__HOST = "127.0.0.1";
            ATUIN_METRICS__PORT = toString cfg.metrics.port;
          };
        };

        # Dedicated userspace-networking Tailscale node with its own persistent identity,
        # IP, socket, and exclusive tag:atuin-server (never shares primary falcon identity).
        atuin-tailscaled = {
          description = "Dedicated Tailscale daemon for Atuin sync server";
          after = ["network-online.target"];
          wants = ["network-online.target"];
          wantedBy = ["multi-user.target"];

          serviceConfig = {
            Type = "simple";
            User = "atuin-tailscale";
            Group = "atuin-tailscale";
            StateDirectory = "atuin-tailscale";
            StateDirectoryMode = "0700";
            RuntimeDirectory = "atuin-tailscale";
            RuntimeDirectoryMode = "0750";
            ExecStart = "${pkgs.tailscale}/bin/tailscaled --tun=userspace-networking --statedir=${tsStateDir} --state=${tsStateDir}/tailscaled.state --socket=${tsSocket} --port=0";
            Restart = "on-failure";
            RestartSec = "5s";

            CapabilityBoundingSet = "";
            LockPersonality = true;
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            UMask = "0077";
          };
        };

        atuin-tailscale-serve = {
          description = "Configure tailnet-only HTTPS Serve on the dedicated Atuin Tailscale node";
          after = [
            "network-online.target"
            "atuin.service"
            "atuin-tailscaled.service"
          ];
          requires = ["atuin-tailscaled.service"];
          wants = [
            "atuin.service"
            "network-online.target"
          ];
          wantedBy = ["multi-user.target"];

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = "atuin-tailscale";
            Group = "atuin-tailscale";
            ExecStart = lib.getExe atuinTailscaleServe;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectHome = true;
            ProtectSystem = "strict";
          };
        };
      };

      system.activationScripts.atuin-tailscale-auth-key = lib.mkIf (cfg.tailscale.authKeyPassageEntry != null) {
        deps = ["users"];
        text =
          # bash
          ''
            export HOME=/root

            install -d -m 700 -o atuin-tailscale -g atuin-tailscale ${tsStateDir}

            TS_AUTH_KEY="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg cfg.tailscale.authKeyPassageEntry} 2>/dev/null || true)"
            if [ -n "$TS_AUTH_KEY" ]; then
              printf '%s\n' "$TS_AUTH_KEY" > ${tsAuthKeyFile}.tmp
              chown atuin-tailscale:atuin-tailscale ${tsAuthKeyFile}.tmp
              chmod 600 ${tsAuthKeyFile}.tmp
              mv -f ${tsAuthKeyFile}.tmp ${tsAuthKeyFile}
            else
              rm -f ${tsAuthKeyFile} ${tsAuthKeyFile}.tmp
            fi
          '';
      };

      services.victoriametrics.prometheusConfig.scrape_configs = lib.mkIf cfg.metrics.enable [
        {
          job_name = "atuin";
          scrape_interval = "15s";
          metrics_path = "/metrics";
          static_configs = [
            {
              targets = ["127.0.0.1:${toString cfg.metrics.port}"];
              labels = {
                instance = hostName;
                type = "sync";
              };
            }
          ];
        }
      ];
    }
    (lib.mkIf cfg.backup.enable {
      security.sudo.extraRules = [
        {
          users = ["admin"];
          runAs = "atuin";
          commands = [
            {
              command = lib.getExe atuinBackupSnapshot;
              options = ["NOPASSWD"];
            }
          ];
        }
      ];

      systemd.tmpfiles.rules = [
        "d ${backupDir} 0750 atuin users -"
        # Setgid ensures snapshots created by user `atuin` inherit group `users`
        # so Dagu (`admin:users`) can read them without adding `admin` to `atuin`.
        "d ${snapshotDir} 2750 atuin users -"
      ];

      system.activationScripts.backups-atuin = {
        deps = ["users"];
        text =
          # bash
          ''
            export HOME=/root

            mkdir -p ${snapshotDir}
            chown atuin:users ${backupDir} ${snapshotDir}
            chmod 750 ${backupDir}
            chmod 2750 ${snapshotDir}

            AWS_ACCESS_KEY_ID="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/atuin/b2.key-id 2>/dev/null || true)"
            AWS_SECRET_ACCESS_KEY="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/atuin/b2.key 2>/dev/null || true)"
            RESTIC_PASSWORD="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/atuin/restic 2>/dev/null || true)"
            HEALTHCHECKS_URL="$(${pkgs.passage}/bin/passage hosts/${hostName}/backups/atuin/healthchecks-url 2>/dev/null || true)"

            cat << EOF > ${backupEnvFile}
            AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID
            AWS_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY
            RESTIC_PASSWORD=$RESTIC_PASSWORD
            RESTIC_REPOSITORY=${cfg.backup.repository}
            HEALTHCHECKS_URL=$HEALTHCHECKS_URL
            EOF
            chown admin:users ${backupEnvFile}
            chmod 600 ${backupEnvFile}
          '';
      };
    })
    (lib.optionalAttrs hasDagu {
      services.dagu = lib.mkIf (cfg.backup.enable && config.services.dagu.enable) {
        dags =
          {
            backup-atuin = backupDag;
          }
          // mkResticRestoreDags {
            inherit pkgs;
            name = "atuin";
            displayName = "Atuin";
            inherit (cfg.backup) repository validateSchedule;
            envFile = backupEnvFile;
            validateLines = [
              ''${lib.getExe atuinVerifyRestore} "$VALIDATE_DIR${snapshotDir}/atuin-server.db"''
            ];
          };
      };
    })
  ]);
}
