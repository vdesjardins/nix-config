{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.smartd;

  managedDiscordEnvFile = "/var/lib/smartd/discord.env";
  effectiveDiscordEnvFile =
    if cfg.discordWebhookEnvFile != null
    then cfg.discordWebhookEnvFile
    else if cfg.discordWebhookPassageEntry != null
    then managedDiscordEnvFile
    else "";

  smartdNotify = pkgs.writeShellApplication {
    name = "smartd-notify";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      dbus
      gnused
      inetutils
      jq
      util-linux
    ];
    text = ''
      export SMARTD_HOSTNAME=${lib.escapeShellArg config.networking.fqdnOrHostName}
      export SMARTD_NOTIFY_WALL=${lib.escapeShellArg (
        if cfg.wallNotify
        then "1"
        else "0"
      )}
      export SMARTD_NOTIFY_DBUS=${lib.escapeShellArg (
        if cfg.desktopNotify
        then "1"
        else "0"
      )}
      export SMARTD_DISCORD_WEBHOOK_ENV_FILE=${lib.escapeShellArg effectiveDiscordEnvFile}
      ${builtins.readFile ./smartd-notify.sh}
    '';
  };

  monitoredFlags = lib.concatStringsSep " " (
    # smartd logs on every poll, but -M daily throttles the exec notification
    # per device and warning type; the persistent state survives restarts.
    [
      "-a"
      "-m"
      "<nomailer>"
      "-M"
      "daily"
      "-M"
      "exec"
      (lib.getExe smartdNotify)
    ]
    ++ lib.optionals (cfg.schedule != null && cfg.schedule != "") [
      "-s"
      cfg.schedule
    ]
  );
  smartMetricNames = "smartctl_device_(smart_status|critical_warning|media_errors(_total)?|available_spare(_threshold)?|temperature|percentage_used)";
in {
  imports = [../alloy/options.nix];

  options.modules.smartd = {
    enable = lib.mkEnableOption "proactive SMART disk health monitoring and alerting via smartd";

    metricsCollector = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum ["victoriametrics" "alloy"]);
      default = null;
      description = "Collector for the loopback SMART exporter. Alloy requires the local OTLP relay.";
    };

    desktopNotify = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Send desktop notifications via systembus-notify when smartd detects a disk issue.";
    };

    wallNotify = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Broadcast smartd alerts to active terminal sessions via wall.";
    };

    schedule = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "(S/../.././02|L/../../7/04)";
      description = "smartd self-test schedule regex passed to -s (defaults to daily short at 02:00 and weekly long on Sunday at 04:00).";
    };

    discordWebhookEnvFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/var/lib/smartd/discord.env";
      description = "Optional path to an environment file containing DISCORD_WEBHOOK=... for remote SMART alerts.";
    };

    discordWebhookPassageEntry = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "hosts/home-server/smartd/discord-webhook";
      description = "Optional Passage entry containing a Discord webhook URL, provisioned to /var/lib/smartd/discord.env on activation.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.discordWebhookEnvFile != null && cfg.discordWebhookPassageEntry != null);
        message = "modules.smartd: set at most one of discordWebhookEnvFile or discordWebhookPassageEntry.";
      }
    ];

    environment.systemPackages = with pkgs; [
      nvme-cli
      smartmontools
    ];

    system.activationScripts.smartd-secrets = lib.mkIf (cfg.discordWebhookPassageEntry != null) {
      text = ''
        export HOME=/root
        install -d -m 700 -o root -g root /var/lib/smartd
        DISCORD_WEBHOOK="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg cfg.discordWebhookPassageEntry} 2>/dev/null || true)"
        if [ -z "$DISCORD_WEBHOOK" ]; then
          echo "Warning: passage secret ${cfg.discordWebhookPassageEntry} not found; keeping any existing smartd Discord configuration." >&2
        else
          discord_env_tmp="$(mktemp ${managedDiscordEnvFile}.XXXXXX)"
          printf 'DISCORD_WEBHOOK=%s\n' "$DISCORD_WEBHOOK" > "$discord_env_tmp"
          mv -f "$discord_env_tmp" ${managedDiscordEnvFile}
        fi
      '';
    };

    services = {
      prometheus.exporters.smartctl = lib.mkIf (cfg.metricsCollector != null) {
        enable = true;
        listenAddress = "127.0.0.1";
        port = 9633;
        maxInterval = "2m";
      };

      victoriametrics.prometheusConfig.scrape_configs = lib.mkIf (cfg.metricsCollector == "victoriametrics") [
        {
          job_name = "smartctl";
          scrape_interval = "1m";
          static_configs = [
            {
              targets = ["127.0.0.1:9633"];
              labels = {
                host = config.networking.hostName;
                instance = config.networking.hostName;
                service = "smartd";
              };
            }
          ];
          # Only ship alert inputs, not the device info metric with serial numbers.
          metric_relabel_configs = [
            {
              source_labels = ["__name__"];
              regex = smartMetricNames;
              action = "keep";
            }
          ];
        }
      ];

      alloy.extraConfigFiles.smartd = lib.mkIf (cfg.metricsCollector == "alloy") (pkgs.replaceVars ./smartd.alloy {
        inherit smartMetricNames;
        host = config.networking.hostName;
      });

      smartd = {
        enable = true;
        autodetect = true;
        # Keep running when no SMART-capable devices are present (e.g. Raspberry Pi SD card)
        # and persist state across reboots so scheduled self-tests stay on cadence.
        extraOptions = [
          "-q"
          "never"
          "-s"
          "/var/lib/smartd/smartd."
        ];
        defaults.monitored = monitoredFlags;
        # Disable upstream's built-in notification wrapper so smartd invokes our
        # unified smartd-notify script (journal + wall + optional D-Bus + optional Discord).
        notifications = {
          mail.enable = lib.mkForce false;
          wall.enable = lib.mkForce false;
          x11.enable = lib.mkForce false;
          systembus-notify.enable = lib.mkForce false;
        };
      };

      systembus-notify.enable = lib.mkIf cfg.desktopNotify true;
    };

    systemd.services.smartd.serviceConfig.StateDirectory = "smartd";
  };
}
