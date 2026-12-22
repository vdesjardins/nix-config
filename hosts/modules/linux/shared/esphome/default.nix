{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.esphome;
  inherit (config.networking) hostName;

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

  syncConfig = pkgs.writeShellApplication {
    name = "esphome-sync-config";
    runtimeInputs = with pkgs; [
      coreutils
      passage
    ];
    text = ''
      export ESPHOME_SRC=${lib.escapeShellArg deviceConfigs}
      export ESPHOME_DEST=${lib.escapeShellArg "${cfg.dataDir}/config"}
      export ESPHOME_SECRETS_ENTRIES=${lib.escapeShellArg (lib.concatStringsSep "\n" cfg.secretsPassageEntries)}
      ${builtins.readFile ./sync-config.sh}
    '';
  };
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
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0755 root root -"
      "d ${cfg.dataDir}/config 0755 root root -"
      "d ${cfg.dataDir}/cache 0755 root root -"
    ];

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

    systemd.services.podman-esphome.serviceConfig.ExecStartPre = ["+${lib.getExe syncConfig}"];
  };
}
