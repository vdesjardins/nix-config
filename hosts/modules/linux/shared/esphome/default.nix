{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.esphome;
  inherit (config.networking) hostName;
  ifaces = import ../grafana/lib/interfaces.nix;

  deviceConfigs = lib.fileset.toSource {
    root = ./devices;
    fileset = lib.fileset.fileFilter (file: file.name != "secrets.yaml") ./devices;
  };

  # One passage entry per device config, named after its file, plus one shared entry.
  deviceNames = lib.pipe (builtins.readDir ./devices) [
    (lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".yaml" name && name != "secrets.yaml"))
    lib.attrNames
    (map (lib.removeSuffix ".yaml"))
  ];

  entityRefsFile = "${cfg.dataDir}/entity-refs.json";

  syncConfig = pkgs.writeShellApplication {
    name = "esphome-sync-config";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      passage
    ];
    text = ''
      export ESPHOME_SRC=${lib.escapeShellArg deviceConfigs}
      export ESPHOME_DEST=${lib.escapeShellArg "${cfg.dataDir}/config"}
      export ESPHOME_ENTITY_REFS=${lib.escapeShellArg entityRefsFile}
      export ESPHOME_SECRETS_ENTRIES=${lib.escapeShellArg (lib.concatStringsSep "\n" cfg.secretsPassageEntries)}
      ${builtins.readFile ./sync-config.sh}
    '';
  };

  healthExporter = pkgs.writers.writePython3Bin "esphome-health-exporter" {
    flakeIgnore = ["E501" "E203" "W503"];
  } (builtins.readFile ./health_exporter.py);
in {
  options.modules.esphome = {
    enable = lib.mkEnableOption "the ESPHome dashboard container, which builds and updates ESPHome devices";

    image = lib.mkOption {
      type = lib.types.str;
      # renovate: datasource=docker depName=ghcr.io/esphome/esphome
      default = "ghcr.io/esphome/esphome:2026.12.2";
      description = "ESPHome container image.";
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/esphome";
      description = "Holds the synced device configs (config/) and the build cache (cache/).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 6052;
      description = "Device Builder port. It listens on loopback only because it has no login.";
    };

    secretsPassagePrefix = lib.mkOption {
      type = lib.types.str;
      default = "hosts/${hostName}/esphome";
      description = ''
        Passage prefix of the secrets. `<prefix>/common` holds what every device shares
        (Wi-Fi, LAN); `<prefix>/devices/<name>` holds the keys of `devices/<name>.yaml`,
        each prefixed with the device name. Together they form secrets.yaml.
      '';
    };

    secretsPassageEntries = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = ["${cfg.secretsPassagePrefix}/common"] ++ map (name: "${cfg.secretsPassagePrefix}/devices/${name}") deviceNames;
      description = "The passage entries concatenated into secrets.yaml, derived from the device configs.";
    };

    healthExporter = {
      enable =
        lib.mkEnableOption "loopback Prometheus exporter for ESPHome device last-seen and HA entity refs"
        // {default = true;};

      port = lib.mkOption {
        type = lib.types.port;
        default = 9119;
        description = "Loopback port of the ESPHome health exporter.";
      };

      extraEntityRefs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Entity ids to check besides those the device configs name, such as the sources behind an alias.";
      };

      haEntityRegistry = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "/data/home-assistant/config/.storage/core.entity_registry";
        description = "Path to Home Assistant's core.entity_registry JSON used to verify entity refs. Null disables the check.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.oci-containers.containers.esphome = {
      inherit (cfg) image;

      environment.TZ = config.time.timeZone;

      # ESPHome 2026.12 runs ESPHome Device Builder for `dashboard`. Its remote-build
      # peer-link listens on all interfaces unless told otherwise, and falcon has no firewall.
      cmd = [
        "dashboard"
        "--host"
        "127.0.0.1"
        "--port"
        (toString cfg.port)
        "--remote-build-host"
        "127.0.0.1"
        "/config"
      ];

      extraOptions = ["--network=host"];

      volumes = [
        "${cfg.dataDir}/config:/config"
        "${cfg.dataDir}/cache:/cache"
      ];
    };

    systemd = {
      tmpfiles.rules = [
        "d ${cfg.dataDir} 0755 root root -"
        "d ${cfg.dataDir}/config 0755 root root -"
        "d ${cfg.dataDir}/cache 0755 root root -"
      ];

      services = {
        podman-esphome.serviceConfig.ExecStartPre = ["+${lib.getExe syncConfig}"];

        esphome-health-exporter = lib.mkIf cfg.healthExporter.enable {
          description = "Loopback Prometheus exporter for ESPHome device freshness and HA entity refs";
          wantedBy = ["multi-user.target"];
          after = ["network.target"];
          path = [config.systemd.package];
          serviceConfig = {
            ExecStart = lib.concatStringsSep " " ([
                (lib.getExe healthExporter)
                "--listen"
                "127.0.0.1"
                "--port"
                (toString cfg.healthExporter.port)
                "--devices"
                (lib.escapeShellArg (lib.concatStringsSep "," deviceNames))
                "--journal-unit"
                "podman-esphome.service"
                "--entity-refs"
                (lib.escapeShellArg entityRefsFile)
              ]
              ++ lib.concatMap (id: ["--entity-ref" (lib.escapeShellArg id)]) cfg.healthExporter.extraEntityRefs
              ++ lib.optionals (cfg.healthExporter.haEntityRegistry != null) [
                "--ha-registry"
                (lib.escapeShellArg cfg.healthExporter.haEntityRegistry)
              ]);
            Restart = "on-failure";
            RestartSec = "5s";
            DynamicUser = true;
            SupplementaryGroups = ["systemd-journal"];
            NoNewPrivileges = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelTunables = true;
            ProtectControlGroups = true;
            RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
            CapabilityBoundingSet = "";
            SystemCallArchitectures = "native";
            ReadOnlyPaths =
              ["-${entityRefsFile}"]
              ++ lib.optional (cfg.healthExporter.haEntityRegistry != null) "-${cfg.healthExporter.haEntityRegistry}";
          };
        };
      };
    };

    services.victoriametrics.prometheusConfig.scrape_configs = lib.mkIf cfg.healthExporter.enable [
      {
        job_name = "esphome-health";
        scrape_interval = "60s";
        static_configs = [
          {
            targets = ["127.0.0.1:${toString cfg.healthExporter.port}"];
            labels = ifaces.targetLabels {
              service = "esphome";
              type = "esphome";
            };
          }
        ];
      }
    ];
  };
}
