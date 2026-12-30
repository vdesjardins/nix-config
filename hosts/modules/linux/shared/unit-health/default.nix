{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.modules.unitHealth;
  directory = "/run/unit-health";

  unitList = mkOption {
    type = types.listOf types.str;
    default = [];
  };

  configFile = pkgs.writeText "unit-health.json" (builtins.toJSON {
    host = config.networking.hostName;
    inherit (cfg) criticalUnits userTimers spotifyConnectUnits secretChecks;
  });
in {
  imports = [../alloy/options.nix];

  options.modules.unitHealth = {
    enable = lib.mkEnableOption "health metrics for systemd system and user units, shipped through the local Alloy relay";

    user = mkOption {
      type = types.str;
      description = "Account whose user manager is inspected. It needs lingering to be watched while logged out.";
    };

    interval = mkOption {
      type = types.str;
      default = "1min";
      description = "systemd time span between two collections.";
    };

    criticalUnits = {
      system = unitList // {description = "System units that must stay active.";};
      user = unitList // {description = "User units that must stay active.";};
    };

    userTimers = mkOption {
      type = types.attrsOf types.ints.positive;
      default = {};
      example = {"backup.timer" = 129600;};
      description = "User timers that must be active and have fired within this many seconds.";
    };

    spotifyConnectUnits = unitList // {description = "User units that must answer the local Spotify Connect discovery request.";};

    secretChecks = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          identityFile = mkOption {
            type = types.str;
            description = "Passage identity the unattended consumer reads with.";
          };
          entries = mkOption {
            type = types.listOf types.str;
            description = "Entries that identity must decrypt without interaction.";
          };
        };
      });
      default = {};
      description = "Unattended secret consumers, named after the consumer.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.modules.otelRelay.enable or false;
        message = "modules.unitHealth ships metrics through modules.otelRelay, which must be enabled.";
      }
    ];

    services.alloy.extraConfigFiles.unit-health = pkgs.replaceVars ./unit-health.alloy {inherit directory;};

    systemd.services.unit-health = {
      description = "Collect systemd unit and application health";
      path = [config.systemd.package pkgs.iproute2 pkgs.passage pkgs.rage];
      environment.PASSAGE_AGE = lib.getExe pkgs.rage;
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        ExecStart = "${lib.getExe pkgs.python3} -I ${./unit_health.py} ${configFile} ${directory}/unit-health.prom";
        RuntimeDirectory = "unit-health";
        RuntimeDirectoryMode = "0755";
        RuntimeDirectoryPreserve = true;
        TimeoutStartSec = "5min";
        # One start and stop line a minute would drown the journal.
        LogLevelMax = "warning";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = "read-only";
        ProtectSystem = "strict";
      };
    };

    systemd.timers.unit-health = {
      description = "Collect unit health periodically";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = cfg.interval;
        AccuracySec = "5s";
      };
    };
  };
}
