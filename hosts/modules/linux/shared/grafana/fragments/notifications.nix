# Discord contact point, notification policy tree and message template.
# Owns notification delivery only; rules live in sibling fragments. The
# webhook URL is a runtime secret: it is read from a root-provisioned file via
# Grafana `$__file{}` and never enters the Nix store.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.grafanaDiscordNotifications;
  ifaces = import ../lib/interfaces.nix;

  contactPointName = "falcon-discord";
  auditContactPointName = "falcon-audit-discord";
  auditWebhookEntry = "hosts/${ifaces.host}/grafana/audit-discord-webhook";
  muteAllTiming = "falcon-mute-all";
  maintenanceTiming = "falcon-maintenance";

  template = lib.replaceStrings ["@GRAFANA_URL@"] [(lib.removeSuffix "/" cfg.externalUrl)] (builtins.readFile ../templates/discord.tmpl);

  # Unprovisioned secret: point at an unresolvable host so Grafana starts and
  # reports a failed notification instead of refusing to load provisioning.
  placeholderUrl = "https://webhook-not-provisioned.invalid/";

  activateWebhook = entry: file: {
    deps = ["users" "groups"];
    text = ''
      (
        # nixos-rebuild over sudo loses $HOME, which passage needs.
        export HOME=/root
        install -d -m 700 -o grafana -g grafana ${lib.escapeShellArg (dirOf file)}
        if ! url="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg entry} 2>/dev/null)" || [ -z "$url" ]; then
          echo "Warning: passage secret ${entry} not found; keeping the existing webhook or using a placeholder." >&2
          if [ -s ${lib.escapeShellArg file} ]; then
            exit 0
          fi
          url=${lib.escapeShellArg placeholderUrl}
        fi
        # Rewrite only on change so the restart path unit fires on rotation only.
        if ! printf '%s\n' "$url" | ${pkgs.diffutils}/bin/cmp -s - ${lib.escapeShellArg file}; then
          printf '%s\n' "$url" > ${lib.escapeShellArg file}.tmp
          chown grafana:grafana ${lib.escapeShellArg file}.tmp
          chmod 400 ${lib.escapeShellArg file}.tmp
          mv -f ${lib.escapeShellArg file}.tmp ${lib.escapeShellArg file}
        fi
      )
    '';
  };

  maintenance = lib.optionals (cfg.maintenanceWindows != []) [maintenanceTiming];
in {
  options.modules.grafanaDiscordNotifications = {
    enable = lib.mkEnableOption "Grafana Discord alert notifications" // {default = true;};

    webhookPassageEntry = lib.mkOption {
      type = lib.types.str;
      default = "hosts/${ifaces.host}/grafana/discord-webhook";
      description = "Passage entry holding the Discord webhook URL, copied to `webhookFile` on activation.";
    };

    webhookFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/grafana/secrets/discord-webhook";
      description = "Runtime file (owner grafana, mode 0400) Grafana reads the webhook URL from.";
    };

    auditEvents = {
      enable = lib.mkEnableOption "the dedicated Discord contact point for audit event detections";
      webhookFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/grafana/secrets/audit-discord-webhook";
        description = "Runtime file holding the dedicated security channel webhook.";
      };
    };

    externalUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://grafana.kube-stack.org";
      description = "Public Grafana URL used for dashboard, silence and log links.";
    };

    maintenanceWindows = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [];
      example = [
        {
          weekdays = ["monday"];
          times = [
            {
              start_time = "02:00";
              end_time = "03:00";
            }
          ];
          location = "America/Toronto";
        }
      ];
      description = ''
        Grafana time intervals during which warning and info notifications are
        muted. Critical alerts are never muted. Ad-hoc maintenance uses a Grafana
        silence on the `host`/`service` labels instead.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.grafana.settings.server.root_url = lib.mkDefault "${lib.removeSuffix "/" cfg.externalUrl}/";

    services.grafana.provision.alerting = {
      templates.settings.templates = [
        {
          orgId = 1;
          name = "falcon-discord";
          inherit template;
        }
      ];

      contactPoints.settings.contactPoints =
        [
          {
            orgId = 1;
            name = contactPointName;
            receivers = [
              {
                uid = contactPointName;
                type = "discord";
                disableResolveMessage = false;
                settings = {
                  url = "$__file{${cfg.webhookFile}}";
                  title = ''{{ template "falcon.discord.title" . }}'';
                  message = ''{{ template "falcon.discord.message" . }}'';
                  use_discord_username = false;
                };
              }
            ];
          }
        ]
        ++ lib.optionals cfg.auditEvents.enable [
          {
            orgId = 1;
            name = auditContactPointName;
            receivers = [
              {
                uid = auditContactPointName;
                type = "discord";
                disableResolveMessage = true;
                settings = {
                  url = "$__file{${cfg.auditEvents.webhookFile}}";
                  title = ''{{ template "falcon.audit.title" . }}'';
                  message = ''{{ template "falcon.audit.message" . }}'';
                  use_discord_username = false;
                };
              }
            ];
          }
        ];

      # Grafana rejects a contact point without integrations, so info alerts
      # (kept visible in the UI, never sent) use an always-active mute timing.
      muteTimings.settings.muteTimes =
        [
          {
            orgId = 1;
            name = muteAllTiming;
            time_intervals = [
              {
                times = [
                  {
                    start_time = "00:00";
                    end_time = "24:00";
                  }
                ];
              }
            ];
          }
        ]
        ++ lib.optionals (cfg.maintenanceWindows != []) [
          {
            orgId = 1;
            name = maintenanceTiming;
            time_intervals = cfg.maintenanceWindows;
          }
        ];

      # Grafana holds a single policy tree per organisation: only this
      # fragment may provision policies.
      policies.settings.policies = [
        {
          orgId = 1;
          receiver = contactPointName;
          group_by = ["host" "service" "alertname"];
          group_wait = "30s";
          group_interval = "5m";
          repeat_interval = "12h";
          routes =
            lib.optionals cfg.auditEvents.enable [
              {
                receiver = auditContactPointName;
                object_matchers = [
                  ["audit_notification" "=" ifaces.auditEventRoute]
                  ["audit_at" "=~" ".+"]
                ];
                # Group by rule and host so bursts (e.g. rebuilds or rule reloads)
                # send one Discord request instead of hitting the 5-req/2s webhook limit.
                group_by = ["alertname" "host"];
                group_wait = "30s";
                # Shorter than the 15m audit lookback so later events in the same
                # window are delivered instead of expiring silently.
                group_interval = "5m";
                repeat_interval = "24h";
              }
            ]
            ++ [
              {
                receiver = contactPointName;
                object_matchers = [["service" "=" "smartd"]];
                repeat_interval = "24h";
              }
              {
                receiver = contactPointName;
                object_matchers = [["severity" "=" "critical"]];
                group_wait = "10s";
                group_interval = "2m";
                repeat_interval = "4h";
              }
              {
                receiver = contactPointName;
                object_matchers = [["severity" "=" "warning"]];
                group_wait = "1m";
                group_interval = "10m";
                repeat_interval = "24h";
                mute_time_intervals = maintenance;
              }
              {
                receiver = contactPointName;
                object_matchers = [["severity" "=" "info"]];
                mute_time_intervals = [muteAllTiming];
              }
            ];
        }
      ];
    };

    system.activationScripts.grafana-discord-webhook =
      activateWebhook cfg.webhookPassageEntry cfg.webhookFile;
    system.activationScripts.grafana-audit-discord-webhook = lib.mkIf cfg.auditEvents.enable (
      activateWebhook auditWebhookEntry cfg.auditEvents.webhookFile
    );

    # Grafana reads the webhook only while provisioning, so a rotated secret
    # needs a restart to take effect.
    systemd = {
      paths = {
        grafana-audit-discord-webhook = lib.mkIf cfg.auditEvents.enable {
          wantedBy = ["multi-user.target"];
          pathConfig = {
            PathChanged = cfg.auditEvents.webhookFile;
            Unit = "grafana-discord-webhook.service";
          };
        };
        grafana-discord-webhook = {
          wantedBy = ["multi-user.target"];
          pathConfig.PathChanged = cfg.webhookFile;
        };
      };
      services.grafana-discord-webhook = {
        description = "Restart Grafana after the Discord webhook changed";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/systemctl try-restart grafana.service";
        };
      };
    };
  };
}
