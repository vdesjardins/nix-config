{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extraModules: extraConfig:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = {
        inputs = flake.inputs // {self = flake;};
      };
      modules =
        [
          ../default.nix
          ({
              system.stateVersion = "24.11";
              networking.hostName = "falcon";
              fileSystems."/" = {
                device = "/dev/null";
                fsType = "ext4";
              };
              boot.loader.grub.enable = false;
            }
            // extraConfig)
        ]
        ++ extraModules;
    }).config;

  disabledCfg = evalHost [] {modules.atuinServer.enable = false;};
  enabledCfg = evalHost [] {modules.atuinServer.enable = true;};
  daguCfg = evalHost [../../dagu/default.nix] {
    modules.atuinServer.enable = true;
    services.dagu.enable = true;
  };
  daguDisabledAtuinCfg = evalHost [../../dagu/default.nix] {
    modules.atuinServer.enable = false;
    services.dagu.enable = true;
  };

  atuinBackupSnapshot = pkgs.writeShellApplication {
    name = "atuin-backup-snapshot";
    runtimeInputs = with pkgs; [
      coreutils
      sqlite
    ];
    text = builtins.readFile ../atuin-backup-snapshot.sh;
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
    text = builtins.readFile ../atuin-verify-restore.sh;
  };

  atuinTailscaleServe = pkgs.writeShellApplication {
    name = "atuin-tailscale-serve";
    runtimeInputs = with pkgs; [
      coreutils
      jq
    ];
    text = builtins.readFile ../atuin-tailscale-serve.sh;
  };

  backupDagText = builtins.readFile daguCfg.services.dagu.dags.backup-atuin;
  validateRestoreDagText = builtins.readFile daguCfg.services.dagu.dags.validate-restore-atuin;

  atuinSvc = enabledCfg.systemd.services.atuin;
  tsDaemonSvc = enabledCfg.systemd.services.atuin-tailscaled;
  tsServeSvc = enabledCfg.systemd.services.atuin-tailscale-serve;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-atuin-off = !disabledCfg.services.atuin.enable;
    disabled-leaves-no-tailscale-units =
      !(disabledCfg.systemd.services ? atuin-tailscaled)
      && !(disabledCfg.systemd.services ? atuin-tailscale-serve);
    disabled-leaves-no-backup-artifacts =
      !(disabledCfg.system.activationScripts ? backups-atuin)
      && !(disabledCfg.system.activationScripts ? atuin-tailscale-auth-key)
      && !(builtins.any (r: (r.runAs or "") == "atuin") disabledCfg.security.sudo.extraRules);
    disabled-leaves-no-dagu-dags =
      !(daguDisabledAtuinCfg.services.dagu.dags ? backup-atuin)
      && !(daguDisabledAtuinCfg.services.dagu.dags ? validate-restore-atuin)
      && !(daguDisabledAtuinCfg.services.dagu.dags ? restore-atuin);

    enabled-uses-sqlite-not-postgresql =
      enabledCfg.services.atuin.enable
      && !enabledCfg.services.atuin.database.createLocally
      && !enabledCfg.services.postgresql.enable
      && enabledCfg.services.atuin.database.uri == "sqlite:///var/lib/atuin/atuin-server.db";

    enabled-binds-loopback-and-closes-registration =
      enabledCfg.services.atuin.host
      == "127.0.0.1"
      && enabledCfg.services.atuin.port == 8888
      && !enabledCfg.services.atuin.openFirewall
      && !enabledCfg.services.atuin.openRegistration;

    enabled-uses-persistent-static-user-state-dir =
      !atuinSvc.serviceConfig.DynamicUser
      && atuinSvc.serviceConfig.User == "atuin"
      && atuinSvc.serviceConfig.Group == "atuin"
      && atuinSvc.serviceConfig.StateDirectory == "atuin";

    enabled-exposes-metrics-on-loopback-and-scrapes =
      atuinSvc.environment.ATUIN_METRICS__ENABLE
      == "true"
      && atuinSvc.environment.ATUIN_METRICS__HOST == "127.0.0.1"
      && atuinSvc.environment.ATUIN_METRICS__PORT == "8889"
      && builtins.any (j: j.job_name == "atuin") enabledCfg.services.victoriametrics.prometheusConfig.scrape_configs;

    enabled-runs-isolated-dedicated-tailscale-node =
      tsDaemonSvc.serviceConfig.User
      == "atuin-tailscale"
      && tsDaemonSvc.serviceConfig.StateDirectory == "atuin-tailscale"
      && tsDaemonSvc.serviceConfig.RuntimeDirectory == "atuin-tailscale"
      && lib.hasInfix "--tun=userspace-networking" tsDaemonSvc.serviceConfig.ExecStart
      && lib.hasInfix "--state=/var/lib/atuin-tailscale/tailscaled.state" tsDaemonSvc.serviceConfig.ExecStart
      && lib.hasInfix "--socket=/run/atuin-tailscale/tailscaled.sock" tsDaemonSvc.serviceConfig.ExecStart
      && tsServeSvc.serviceConfig.User == "atuin-tailscale";

    enabled-never-exposes-nginx-or-firewall =
      !enabledCfg.services.nginx.enable
      && !(builtins.any (lib.hasInfix "atuin") (builtins.attrNames enabledCfg.services.nginx.virtualHosts))
      && enabledCfg.networking.firewall.allowedTCPPorts == [];

    enabled-registers-dagu-backup-and-restore-dags =
      daguCfg.services.dagu.dags ? backup-atuin
      && daguCfg.services.dagu.dags ? validate-restore-atuin
      && daguCfg.services.dagu.dags ? restore-atuin
      && builtins.elem "d /var/backups/atuin/snapshots 2750 atuin users -" daguCfg.systemd.tmpfiles.rules
      && lib.hasInfix "sudo -n -u atuin" backupDagText
      && lib.hasInfix "restic backup" backupDagText
      && lib.hasInfix "restic check" backupDagText
      && lib.hasInfix "DISCORD_WEBHOOK" backupDagText
      && lib.hasInfix "HEALTHCHECKS_URL" backupDagText
      && lib.hasInfix "atuin-verify-restore" validateRestoreDagText
      && lib.hasInfix "DISCORD_WEBHOOK" validateRestoreDagText;
  };

  checks = {
    tailscale-serve =
      pkgs.runCommand "test-atuin-tailscale-serve" {
        nativeBuildInputs = with pkgs; [
          bash
          coreutils
          gnugrep
          jq
          python3
        ];
      } ''
        ATUIN_TAILSCALE_SERVE_BIN="${lib.getExe atuinTailscaleServe}" \
          bash ${./tailscale-serve-test.sh}
        touch "$out"
      '';

    backup-restore-drill =
      pkgs.runCommand "test-atuin-backup-restore-drill" {
        nativeBuildInputs = with pkgs; [
          atuin
          bash
          coreutils
          curl
          gnugrep
          jq
          python3
          restic
          sqlite
        ];
      } ''
        ATUIN_BACKUP_SNAPSHOT_BIN="${lib.getExe atuinBackupSnapshot}" \
          ATUIN_VERIFY_RESTORE_BIN="${lib.getExe atuinVerifyRestore}" \
          bash ${./backup-restore-drill.sh}
        touch "$out"
      '';
  };
}
