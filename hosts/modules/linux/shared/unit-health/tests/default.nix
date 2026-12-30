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
          }
        ]
        ++ modules;
    }).config;

  baseline = evalHost [];
  disabled = evalHost [../default.nix];
  withoutRelay = evalHost [
    ../default.nix
    {
      modules.unitHealth = {
        enable = true;
        user = "someone";
      };
    }
  ];

  workstation = flake.nixosConfigurations.v.config;
  falcon = flake.nixosConfigurations.falcon.config;
  execStart = lib.splitString " " workstation.systemd.services.unit-health.serviceConfig.ExecStart;
  alerting = falcon.services.grafana.provision.alerting;
  group = lib.findFirst (g: g.name == "unit-health") null alerting.rules.settings.groups;
  provisioning = name: value: pkgs.writeText "${name}.json" (builtins.toJSON value);
in {
  systems = ["x86_64-linux"];

  assertions = {
    disabled-adds-nothing =
      !(disabled.systemd.services ? unit-health)
      && !(disabled.systemd.timers ? unit-health)
      && disabled.services.alloy.extraConfigFiles == {}
      && disabled.services.alloy.enable == baseline.services.alloy.enable;
    enabled-requires-the-relay =
      lib.any (a: !a.assertion && lib.hasInfix "modules.otelRelay" a.message) withoutRelay.assertions;
    workstation-collects-and-ships =
      workstation.systemd.timers ? unit-health
      && workstation.systemd.services.unit-health.serviceConfig.User == "vince"
      && workstation.services.alloy.extraConfigFiles ? unit-health;
    workstation-watches-spotifyd =
      builtins.elem "spotifyd.service" workstation.modules.unitHealth.criticalUnits.user
      && builtins.elem "spotifyd.service" workstation.modules.unitHealth.spotifyConnectUnits;
    falcon-alerts-and-does-not-collect =
      group
      != null
      && !(falcon.systemd.services ? unit-health)
      && lib.any (r: r.uid == "unit-health-missing-v") group.rules
      && lib.any (r: r.uid == "unit-health-collector-missing-v") group.rules;
  };

  checks = {
    collector = pkgs.runCommand "test-unit-health-collector" {nativeBuildInputs = [pkgs.python3];} ''
      export PYTHONDONTWRITEBYTECODE=1
      cp ${../unit_health.py} unit_health.py
      cp ${./test_unit_health.py} test_unit_health.py
      python3 -m unittest test_unit_health
      touch "$out"
    '';

    alert-probe = let
      inherit (pkgs) grafana;
    in
      pkgs.runCommand "test-unit-health-alert-probe" {
        nativeBuildInputs = [grafana pkgs.grafana-alloy pkgs.victoriametrics pkgs.python3 pkgs.curl pkgs.jq];
        COLLECTOR = ../unit_health.py;
        COLLECTOR_CONFIG = builtins.elemAt execStart 3;
        ALLOY_CONFIG = workstation.services.alloy.configPath;
        STUBS = ./stubs.py;
        GRAFANA_HOME = "${grafana}/share/grafana";
        PROM_PLUGIN_DIR = "${pkgs.grafanaPlugins.prometheus}";
        PROV_RULES = provisioning "rules" {groups = [group];};
        PROV_CONTACT = provisioning "contact" alerting.contactPoints.settings;
        PROV_POLICY = provisioning "policy" alerting.policies.settings;
        PROV_TEMPLATES = provisioning "templates" alerting.templates.settings;
        PROV_MUTE = provisioning "mute" alerting.muteTimings.settings;
        WEBHOOK_FILE = "/tmp/unit-health-probe/discord-webhook";
        MOCK = ../../grafana/tests/discord-mock.py;
      } ''
        # Falcon's contact points name their own runtime webhook files.
        sed -E 's@\$__file\{[^}]*\}@$__file{'"$WEBHOOK_FILE"'}@g' "$PROV_CONTACT" >contact.json
        PROV_CONTACT=$PWD/contact.json bash ${./alert-probe.sh} | tee log
        ! grep -q '^FAIL' log
        touch "$out"
      '';
  };
}
