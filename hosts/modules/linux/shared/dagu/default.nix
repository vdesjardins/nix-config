{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.dagu;
  inherit (config.networking) hostName;
  daguDir = "/var/lib/dagu";
  daguEnvFile = "${daguDir}/env";
  daguDiscordEnvFile = "${daguDir}/discord.env";
  daguPort = 8091;
  daguPkg = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.dagu;
  piPkg = inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.pi;
  piOtelPkg = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pi-opentelemetry;
  logGroup = "dagu-logs";
  grantLogAcl = pkgs.writeShellApplication {
    name = "dagu-grant-log-acl";
    runtimeInputs = with pkgs; [
      acl
      coreutils
      findutils
    ];
    text = builtins.readFile ./grant-log-acl.sh;
  };
  installDagsScript = lib.concatStringsSep "\n" (lib.mapAttrsToList (
      name: dagFile: ''install -m 644 -o admin -g users "${dagFile}" "${daguDir}/dags/${name}.yaml"''
    )
    cfg.dags);
in {
  imports = [../alloy/options.nix];

  options.services.dagu = {
    enable =
      lib.mkEnableOption "Dagu workflow engine"
      // {
        default = true;
      };

    dags = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = "Declarative Dagu workflow YAML files installed into DAGU_DAGS.";
    };

    logs.collect = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Grant the read-only `${logGroup}` group access to step and DAG logs
        and register an Alloy pipeline that ships them.
      '';
    };

    extraPath = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [];
      description = "Additional packages added to the Dagu service PATH.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      services.dagu.dags.nix-update = ./dags/nix-update.yaml;

      environment.systemPackages = with pkgs; [
        beads
        daguPkg
        gh
        git
        nushell
        piPkg
      ];

      system.activationScripts.dagu-secrets.text =
        # bash
        ''
          export HOME=/root

          mkdir -p ${daguDir}/dags ${daguDir}/cache
          chown -R admin:users ${daguDir}
          chmod 750 ${daguDir}

          rm -f ${daguDir}/dags/*.yaml
          ${installDagsScript}
          ln -sfn ${piOtelPkg} ${daguDir}/pi-opentelemetry

          DISCORD_WEBHOOK="$(${pkgs.passage}/bin/passage hosts/${hostName}/dagu/discord-webhook 2>/dev/null || true)"
          GITHUB_PAT="$(${pkgs.passage}/bin/passage hosts/${hostName}/dagu/nix-update/github-token 2>/dev/null || true)"

          cat << EOF > ${daguEnvFile}
          DISCORD_WEBHOOK=$DISCORD_WEBHOOK
          GH_TOKEN=$GITHUB_PAT
          EOF
          chown admin:users ${daguEnvFile}
          chmod 600 ${daguEnvFile}

          cat << EOF > ${daguDiscordEnvFile}
          DISCORD_WEBHOOK=$DISCORD_WEBHOOK
          EOF
          chown admin:users ${daguDiscordEnvFile}
          chmod 600 ${daguDiscordEnvFile}
        '';

      systemd.services.dagu = {
        description = "Dagu workflow engine";
        after = ["network-online.target"];
        wants = ["network-online.target"];
        wantedBy = ["multi-user.target"];

        environment = {
          BEADS_DOLT_SERVER_HOST = "falcon.cerberus-pollux.ts.net";
          BEADS_DOLT_SERVER_PORT = "3307";
          # Dagu strips host variables from steps; without these bd dials port 0.
          DAGU_ENV_PASSTHROUGH_PREFIXES = "BEADS_";
          DAGU_HOME = daguDir;
          DAGU_DAGS = "${daguDir}/dags";
          DAGU_HOST = "127.0.0.1";
          DAGU_PORT = toString daguPort;
          DAGU_PUBLIC_URL = "https://dagu.kube-stack.org";
          DAGU_SERVER_METRICS = "public";
          DAGU_TZ = "America/Toronto";
          PYTHONUNBUFFERED = "1";
          PI_OTEL_ENABLE = "1";
          OTEL_TRACES_EXPORTER = "otlp";
          OTEL_EXPORTER_OTLP_TRACES_ENDPOINT = "http://127.0.0.1:4318/v1/traces";
          OTEL_PRIVACY_PROFILE = "strict";
          OTEL_METRICS_EXPORTER = "otlp";
          OTEL_EXPORTER_OTLP_METRICS_ENDPOINT = "http://127.0.0.1:4318/v1/metrics";
          PI_OTEL_EXTENSION = "${piOtelPkg}/src/index.ts";
        };

        path =
          (with pkgs; [
            bash
            beads
            coreutils
            curl
            daguPkg
            dolt
            gh
            git
            gawk
            gnugrep
            gnused
            nushell
            piPkg
            python3
            restic
            tailscale
            config.nix.package
          ])
          ++ cfg.extraPath;

        serviceConfig = {
          Type = "simple";
          User = "admin";
          Group = "users";
          WorkingDirectory = daguDir;
          ExecStart = "${daguPkg}/bin/dagu start-all";
          Restart = "on-failure";
          RestartSec = "5s";
        };
      };

      services.nginx = {
        enable = true;

        virtualHosts."dagu.kube-stack.org" = {
          forceSSL = true;
          enableACME = true;
          acmeRoot = null;

          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString daguPort}";
            proxyWebsockets = true;
            recommendedProxySettings = true;
            extraConfig = ''
              proxy_buffering off;
              proxy_cache off;
              proxy_read_timeout 3600s;
            '';
          };
        };
      };
    }
    (lib.mkIf cfg.logs.collect {
      users.groups.${logGroup} = {};

      services.alloy.extraConfigFiles.dagu-logs = ./logs.alloy;

      systemd = {
        services = lib.mkMerge [
          {
            dagu-log-acl = {
              description = "Grant ${logGroup} read access to Dagu logs";
              serviceConfig = {
                Type = "oneshot";
                User = "admin";
                Group = "users";
                ExecStart = lib.getExe grantLogAcl;
                Environment = ["DAGU_DIR=${daguDir}" "LOG_GROUP=${logGroup}"];
                NoNewPrivileges = true;
                PrivateTmp = true;
                ProtectHome = true;
                ProtectSystem = "strict";
                ReadWritePaths = [daguDir];
              };
            };
          }
          (lib.mkIf config.services.alloy.enable {
            alloy.serviceConfig.SupplementaryGroups = [logGroup];
          })
        ];

        timers.dagu-log-acl = {
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "1min";
            AccuracySec = "10s";
          };
        };
      };
    })
  ]);
}
