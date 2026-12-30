{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = modules:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules =
        [
          {
            system.stateVersion = "24.11";
            networking.hostName = "test-host";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
            # users/admin.nix sets shell = pkgs.zsh; avoid unrelated warning.
            programs.zsh.enable = true;
          }
        ]
        ++ modules;
    }).config;

  snmpCfg = evalHost [../shared/snmp-exporter.nix];
  mosquittoCfg = evalHost [../shared/mosquitto.nix];
  adminCfg = evalHost [../users/admin.nix];
  networkingCfg = evalHost [../shared/networking.nix];

  workstationCfg = evalHost [../shared/desktop.nix ../users/vince.nix];

  vCfg = flake.nixosConfigurations.v.config;
  falconCfg = flake.nixosConfigurations.falcon.config;

  snmpService = snmpCfg.systemd.services.prometheus-snmp-exporter;
  mosquittoVolumes = mosquittoCfg.virtualisation.oci-containers.containers.mosquitto.volumes;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions =
    {
      networking-enables-wait-online-by-default =
        networkingCfg.systemd.network.wait-online.enable
        && networkingCfg.systemd.services.systemd-networkd-wait-online.enable;

      workstation-user-not-in-docker-group =
        !(builtins.elem "docker" workstationCfg.users.users.vince.extraGroups);
      workstation-has-no-rootful-docker =
        !workstationCfg.virtualisation.docker.enable;
      workstation-docker-is-rootless =
        workstationCfg.virtualisation.docker.rootless.enable
        && workstationCfg.virtualisation.docker.rootless.setSocketVariable;
      workstation-rootless-docker-skips-system-users =
        workstationCfg.systemd.user.services.docker.unitConfig.ConditionUser == "!@system";

      snmp-uses-environment-file =
        snmpCfg.services.prometheus.exporters.snmp.environmentFile == "/var/lib/snmp-exporter/env";
      snmp-runs-rendered-config =
        lib.hasInfix "--config.file=/run/snmp-exporter/config.yml" snmpService.serviceConfig.ExecStart
        && !(lib.hasInfix "--config.expand-environment-variables" snmpService.serviceConfig.ExecStart);
      snmp-renders-into-private-runtime-directory =
        snmpService.serviceConfig.RuntimeDirectory
        == "snmp-exporter"
        && snmpService.serviceConfig.RuntimeDirectoryMode == "0700"
        && lib.hasInfix "/run/snmp-exporter/config.yml" snmpService.serviceConfig.ExecStartPre;
      snmp-activation-uses-passage-entries =
        lib.hasInfix "hosts/test-host/snmp-exporter/trendnet-switch-v2" snmpCfg.system.activationScripts.snmp-exporter-secrets.text
        && lib.hasInfix "hosts/test-host/snmp-exporter/omada-eap-v2" snmpCfg.system.activationScripts.snmp-exporter-secrets.text
        && lib.hasInfix "hosts/test-host/snmp-exporter/ucg-v2" snmpCfg.system.activationScripts.snmp-exporter-secrets.text;
      snmp-path-watches-env-file =
        snmpCfg.systemd.paths.snmp-exporter-secrets.pathConfig.PathChanged
        == "/var/lib/snmp-exporter/env"
        && builtins.elem "multi-user.target" snmpCfg.systemd.paths.snmp-exporter-secrets.wantedBy;

      mosquitto-mounts-runtime-pwfile =
        builtins.elem "/var/lib/mosquitto/pwfile:/mosquitto/config/pwfile:ro" mosquittoVolumes;
      mosquitto-no-store-pwfile =
        !(lib.any (v: lib.hasInfix "-pwfile:" v) mosquittoVolumes);
      mosquitto-activation-uses-passage-entry =
        lib.hasInfix "hosts/test-host/mosquitto/pwfile" mosquittoCfg.system.activationScripts.mosquitto-secrets.text;
      mosquitto-mounts-runtime-aclfile =
        builtins.elem "/var/lib/mosquitto/aclfile:/mosquitto/config/aclfile:ro" mosquittoVolumes;
      mosquitto-path-watches-pwfile =
        mosquittoCfg.systemd.paths.mosquitto-secrets.pathConfig.PathChanged
        == ["/var/lib/mosquitto/pwfile" "/var/lib/mosquitto/aclfile"]
        && builtins.elem "multi-user.target" mosquittoCfg.systemd.paths.mosquitto-secrets.wantedBy;

      admin-no-inline-hashed-password =
        adminCfg.users.users.admin.hashedPassword == null;
      admin-uses-hashed-password-file =
        adminCfg.users.users.admin.hashedPasswordFile == "/var/lib/user-secrets/admin-password-hash";
      admin-activation-runs-before-users =
        builtins.elem "user-admin-password" adminCfg.system.activationScripts.users.deps;
      admin-activation-uses-passage-entry =
        lib.hasInfix "hosts/test-host/users/admin/password-hash" adminCfg.system.activationScripts.user-admin-password.text;
    }
    // lib.optionalAttrs (system == "x86_64-linux") {
      host-v-disables-networkd-wait-online =
        !vCfg.systemd.network.wait-online.enable
        && !vCfg.systemd.services.systemd-networkd-wait-online.enable
        && !vCfg.systemd.units."systemd-networkd-wait-online.service".enable;
      host-falcon-keeps-networkd-wait-online =
        falconCfg.systemd.network.wait-online.enable
        && falconCfg.systemd.services.systemd-networkd-wait-online.enable;
    };

  checks.secrets-activation-probe =
    pkgs.runCommand "test-linux-secrets-activation"
    {
      nativeBuildInputs = [pkgs.bash pkgs.coreutils pkgs.diffutils pkgs.gnugrep pkgs.gnused pkgs.curl pkgs.net-snmp pkgs.prometheus-snmp-exporter pkgs.mosquitto pkgs.python3];
      SNMP_SCRIPT = pkgs.writeText "snmp-activate.sh" snmpCfg.system.activationScripts.snmp-exporter-secrets.text;
      SNMP_CONFIG = snmpCfg.services.prometheus.exporters.snmp.configurationPath;
      SNMP_RENDER = snmpService.serviceConfig.ExecStartPre;
      MOSQUITTO_SCRIPT = pkgs.writeText "mosquitto-activate.sh" mosquittoCfg.system.activationScripts.mosquitto-secrets.text;
      ADMIN_SCRIPT = pkgs.writeText "admin-activate.sh" adminCfg.system.activationScripts.user-admin-password.text;
      PASSAGE = "${pkgs.passage}";
      PROTOCOL_EXPORTER = ../shared/availability-probes/protocol_exporter.py;
    }
    ''
      bash ${./secrets-activation-probe.sh}
      touch $out
    '';
}
