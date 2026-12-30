{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extra:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules =
        [
          ../default.nix
          {
            system.stateVersion = "24.11";
            networking.hostName = "test-host";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
            services.nginx.virtualHosts."app.example.org" = {};
          }
        ]
        ++ extra;
    }).config;

  on = {modules.availabilityProbes.enable = true;};

  fixtureTargets = {
    modules.availabilityProbes.targets = {
      fx-ok = {
        service = "fx";
        kind = "http";
        url = "http://127.0.0.1:18080/ok";
        bodyRegex = "Home Assistant";
        timeout = 3;
      };
      fx-redirect = {
        service = "fx";
        kind = "http";
        layer = "proxy";
        url = "http://127.0.0.1:18080/redirect";
        timeout = 3;
      };
      fx-wrongbody = {
        service = "fx";
        kind = "http";
        url = "http://127.0.0.1:18080/wrongbody";
        bodyRegex = "Home Assistant";
        timeout = 3;
      };
      fx-unauth = {
        service = "fx";
        kind = "http";
        url = "http://127.0.0.1:18080/unauth";
        timeout = 3;
      };
      fx-banner = {
        service = "fx";
        kind = "tcp";
        address = "127.0.0.1:18081";
        bodyRegex = "^SSH-2\\.0-";
        timeout = 3;
      };
      fx-mysql = {
        service = "fx";
        kind = "mysql";
        address = "127.0.0.1";
        port = 3307;
      };
    };
  };

  mixed = evalHost [on fixtureTargets];
  disabled = evalHost [fixtureTargets];
  oneOff = evalHost [on fixtureTargets {modules.availabilityProbes.targets.fx-ok.enable = false;}];
  moduleOff = evalHost [on fixtureTargets {modules.availabilityProbes.enable = lib.mkForce false;}];

  jobs = cfg: lib.listToAttrs (map (j: lib.nameValuePair j.job_name j) (cfg.services.victoriametrics.prometheusConfig.scrape_configs or []));
  probeNames = cfg: lib.concatMap (j: map (s: s.labels.probe) j.static_configs) (builtins.attrValues (jobs cfg));
  failing = cfg: lib.filter (a: !a.assertion) cfg.assertions;
  failsWith = extra: let
    cfg = evalHost ([on] ++ extra);
  in
    lib.length (failing cfg) == 1;

  falcon = flake.nixosConfigurations.falcon.config;
  falconTargets = falcon.modules.availabilityProbes.targets;
  falconJobs = jobs falcon;
  protocolUnit = falcon.systemd.services.falcon-protocol-exporter.serviceConfig;

  python = pkgs.python3;
in {
  systems = ["x86_64-linux"];

  assertions = {
    disabled-registers-nothing =
      !disabled.services.prometheus.exporters.blackbox.enable
      && !(disabled.systemd.services ? falcon-protocol-exporter)
      && probeNames disabled == [];

    module-off-after-targets-removes-everything =
      !moduleOff.services.prometheus.exporters.blackbox.enable
      && !(moduleOff.systemd.services ? falcon-protocol-exporter)
      && probeNames moduleOff == [];

    enabled-binds-loopback-only =
      mixed.services.prometheus.exporters.blackbox.listenAddress
      == "127.0.0.1"
      && lib.hasInfix "--listen 127.0.0.1 " mixed.systemd.services.falcon-protocol-exporter.serviceConfig.ExecStart;

    enabled-creates-one-scrape-job-per-exporter =
      lib.attrNames (jobs mixed) == ["probe-http" "probe-protocol" "probe-tcp"];

    target-disable-removes-only-that-target =
      lib.elem "fx-ok" (probeNames mixed)
      && !(lib.elem "fx-ok" (probeNames oneOff))
      && lib.elem "fx-wrongbody" (probeNames oneOff);

    scrape-labels-follow-shared-contract = let
      sc = lib.head (jobs mixed).probe-tcp.static_configs;
    in
      sc.labels.host
      == "falcon"
      && sc.labels.instance == "falcon"
      && sc.labels.service == "fx"
      && sc.labels.type == "probe"
      && sc.labels.probe == "fx-banner"
      && sc.labels.__param_module == "fx-banner";

    scrape-timeout-exceeds-target-timeout = (jobs mixed).probe-http.scrape_timeout == "12s";

    selfsigned-rejected-for-non-loopback = failsWith [
      {
        modules.availabilityProbes.targets.bad = {
          service = "bad";
          kind = "http";
          url = "https://example.org/";
          loopbackSelfSigned = true;
        };
      }
    ];

    proxy-layer-must-use-declared-vhost = failsWith [
      {
        modules.availabilityProbes.targets.bad = {
          service = "bad";
          kind = "http";
          layer = "proxy";
          url = "https://other.example.org/";
        };
      }
    ];

    proxy-layer-accepts-declared-vhost =
      failing (evalHost [
        on
        {
          modules.availabilityProbes.targets.good = {
            service = "good";
            kind = "http";
            layer = "proxy";
            url = "https://app.example.org/health";
          };
        }
      ])
      == [];

    credential-in-store-rejected = failsWith [
      {
        modules.availabilityProbes.targets.bad = {
          service = "bad";
          kind = "mqtt";
          address = "127.0.0.1";
          port = 1883;
          credentialFile = "${pkgs.writeText "secret" "x"}";
        };
      }
    ];

    target-timeout-must-fit-scrape-timeout = failsWith [
      {
        modules.availabilityProbes.targets.bad = {
          service = "bad";
          kind = "tcp";
          address = "127.0.0.1:1";
          timeout = 30;
        };
      }
    ];

    duplicate-endpoint-rejected = failsWith [
      {
        modules.availabilityProbes.targets = {
          a = {
            service = "d";
            kind = "tcp";
            address = "127.0.0.1:1";
          };
          b = {
            service = "d";
            kind = "tcp";
            address = "127.0.0.1:1";
          };
        };
      }
    ];

    credential-is-loaded-by-systemd-not-embedded = let
      cfg = evalHost [
        on
        {
          modules.availabilityProbes.targets.m = {
            service = "m";
            kind = "mqtt";
            address = "127.0.0.1";
            port = 1883;
            credentialFile = "/run/secrets/mqtt-probe";
          };
        }
      ];
      unit = cfg.systemd.services.falcon-protocol-exporter.serviceConfig;
    in
      unit.LoadCredential
      == ["m:/run/secrets/mqtt-probe"]
      && cfg.systemd.paths.falcon-protocol-exporter-credentials.pathConfig.PathChanged == ["/run/secrets/mqtt-probe"]
      && !(lib.hasInfix "mqtt-probe" (builtins.readFile (lib.head (lib.splitString " " (lib.removePrefix "" (lib.elemAt (lib.splitString " --config " unit.ExecStart) 1))))));

    no-credential-watch-without-credentials =
      !(mixed.systemd.paths ? falcon-protocol-exporter-credentials)
      && !(mixed.systemd.services ? falcon-protocol-exporter-credentials);

    falcon-mqtt-probe-uses-the-broker-monitor-credential =
      lib.hasInfix "${falconTargets.mqtt-backend.credentialFile}.tmp" falcon.system.activationScripts.mosquitto-secrets.text;

    falcon-registers-every-critical-service = let
      services = lib.unique (map (t: t.service) (builtins.attrValues falconTargets));
    in
      lib.all (s: lib.elem s services) ["ha" "frigate" "grafana" "vm" "vl" "dagu" "dolt" "mqtt" "omada" "ittools" "harmonia" "ssh" "alloy"];

    falcon-proxy-and-backend-layers-for-web-services = let
      has = svc: layer: lib.any (t: t.service == svc && t.layer == layer) (builtins.attrValues falconTargets);
    in
      lib.all (s: has s "proxy" && has s "backend") ["ha" "frigate" "grafana" "vm" "vl" "dagu" "omada" "harmonia" "ittools"];

    falcon-jobs-merge-with-existing-scrapes =
      lib.all (j: falconJobs ? ${j}) ["dagu" "victorialogs" "cadvisor" "snmp" "probe-http" "probe-protocol" "probe-tcp" "probe-dns"];

    falcon-no-credentials-in-config =
      lib.all (t: t.credentialFile == null || !(lib.hasPrefix builtins.storeDir t.credentialFile)) (builtins.attrValues falconTargets);

    frigate-api-requires-credential = failsWith [
      {
        modules.availabilityProbes = {
          frigate.cameras = ["cam"];
          targets.bad = {
            service = "f";
            kind = "frigate-api";
          };
        };
      }
    ];

    frigate-api-must-be-loopback = failsWith [
      {
        modules.availabilityProbes = {
          frigate.cameras = ["cam"];
          frigate.apiUrl = "https://example.org:8971";
          targets.bad = {
            service = "f";
            kind = "frigate-api";
            credentialFile = "/run/secrets/frigate";
          };
        };
      }
    ];

    falcon-frigate-stats-credential-is-provisioned = let
      file = falconTargets.frigate-stats.credentialFile;
    in
      lib.elem "frigate-stats:${file}" protocolUnit.LoadCredential
      && lib.hasInfix file falcon.system.activationScripts.frigate-probe-credential.text
      && lib.elem file falcon.systemd.paths.falcon-protocol-exporter-credentials.pathConfig.PathChanged;

    falcon-frigate-credential-removed-with-its-target = let
      off =
        (flake.nixosConfigurations.falcon.extendModules {
          modules = [{modules.availabilityProbes.targets.frigate-stats.enable = false;}];
        }).config;
    in
      !(off.system.activationScripts ? frigate-probe-credential)
      && !(lib.elem falconTargets.frigate-stats.credentialFile off.systemd.paths.falcon-protocol-exporter-credentials.pathConfig.PathChanged);

    falcon-protocol-exporter-is-sandboxed =
      protocolUnit.DynamicUser
      && protocolUnit.CapabilityBoundingSet == ""
      && protocolUnit.RestrictAddressFamilies == ["AF_INET" "AF_INET6"];
  };

  checks = {
    provision-credential = pkgs.runCommand "availability-probes-provision-credential" {nativeBuildInputs = [pkgs.bash pkgs.diffutils];} ''
      bash ${./provision-credential.sh} ${../provision-credential.sh}
      touch $out
    '';

    protocol-exporter = pkgs.runCommand "availability-probes-protocol-exporter" {nativeBuildInputs = [python pkgs.openssl];} ''
      python3 -I ${./test_protocol_exporter.py} ${../protocol_exporter.py}
      touch $out
    '';

    blackbox-semantics = pkgs.runCommand "availability-probes-blackbox-semantics" {nativeBuildInputs = [pkgs.bash];} ''
      bash ${./blackbox-fixtures.sh} \
        ${pkgs.prometheus-blackbox-exporter}/bin/blackbox_exporter \
        ${mixed.services.prometheus.exporters.blackbox.configFile} \
        ${./blackbox-fixtures.py} ${python}/bin/python3 ${pkgs.curl}/bin/curl $out
    '';

    blackbox-unit-config-validates = pkgs.runCommand "availability-probes-blackbox-config" {} ''
      grep -q ${lib.escapeShellArg "checked-blackbox-exporter.conf"} ${pkgs.writeText "exec" falcon.systemd.services.prometheus-blackbox-exporter.serviceConfig.ExecStart}
      touch $out
    '';
  };
}
