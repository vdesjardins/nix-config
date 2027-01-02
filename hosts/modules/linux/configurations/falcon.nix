{
  config,
  lib,
  ...
}: let
  username = "admin";
  hostname = "falcon";
  homeAssistantConfigDir = "/data/home-assistant/config";
in {
  imports = [
    ../../shared.nix
    ../../nix.nix
    ../../tailscale.nix
    ../hardware/beelink.nix
    ../shared
    ../shared/boot.nix
    ../shared/networking.nix
    ../shared/smartd
    ../shared/external-heartbeat
    ../shared/amd.nix
    ../shared/acme.nix
    ../shared/podman.nix
    ../shared/auditd
    ../shared/harmonia.nix
    ../shared/dagu
    ../shared/atuin
    ../shared/dolt-beads
    ../shared/omada-controller.nix
    ../shared/it-tools.nix
    ../shared/frigate.nix
    ../shared/home-assistant
    ../shared/esphome
    ../shared/mosquitto.nix
    ../shared/victoriametrics.nix
    ../shared/grafana
    ../shared/victorialogs.nix
    ../shared/victoriatraces.nix
    ../shared/alloy
    ../shared/snmp-exporter.nix
    ../shared/cadvisor.nix
    ../shared/host-metrics
    ../shared/availability-probes
    ../shared/availability-probes/falcon-targets.nix
    ../users/admin.nix
    (../users + "/${username}.nix")
  ];

  system.stateVersion = "24.11";

  networking = {
    hostName = hostname;
    firewall.enable = false;
    nftables = {
      enable = true;
      tables.falcon_ingestion = {
        family = "inet";
        content = ''
          chain input {
            type filter hook input priority filter; policy accept;
            iifname "lo" accept
            iifname "enp1s0" ip saddr 10.0.0.0/24 ip daddr 10.0.0.50 meta l4proto { tcp, udp } th dport { 10514, 10516 } accept
            iifname "enp1s0" ip saddr 10.0.0.1 ip daddr 10.0.0.50 meta l4proto { tcp, udp } th dport 10518 accept
            meta l4proto { tcp, udp } th dport { 10514, 10516, 10518 } counter drop
            iifname != "tailscale0" tcp dport { 10428, 19428 } counter drop
          }
        '';
      };
    };
  };

  # Do not start wildcard listeners if the ingress filter failed to load.
  systemd.services =
    lib.genAttrs ["alloy" "victoriatraces"] (_: {
      bindsTo = ["nftables.service"];
      after = ["nftables.service"];
    })
    // {
      nginx = {
        bindsTo = ["nftables.service"];
        after = ["nftables.service"];
      };
      audit-rules-nixos.unitConfig.RequiresMountsFor = [homeAssistantConfigDir];
    };

  modules = {
    atuinServer.enable = true;
    esphome = {
      enable = true;
      # An alias sensor outlives a rename of its source, so check the sources too.
      healthExporter.extraEntityRefs = builtins.fromJSON (builtins.readFile ../shared/lib/climate-units.json);
    };
    grafanaEsphomeAlerts.enable = true;
    grafanaNotificationHealthAlerts.enable = true;
    grafanaSmartAlerts.enable = true;
    grafanaUnitHealthAlerts = {
      enable = true;
      expectedHosts = ["v"];
    };
    availabilityProbes.enable = true;

    auditd = {
      enable = true;
      shipTo = "http://127.0.0.1:19428/insert/loki/api/v1/push";
      rotation = {
        files = 30;
        maxFileSizeMiB = 64;
      };
      extraRules = lib.concatMap (arch: [
        "-a always,exit -F arch=${arch} -F dir=/etc/containers -F perm=wa -k container_config"
        "-a always,exit -F arch=${arch} -F dir=${homeAssistantConfigDir} -F perm=wa -k home_assistant_config"
      ]) ["b64" "b32"];
    };

    grafanaDiscordNotifications.auditEvents.enable = true;
    grafanaAuditAlerts = {
      enable = true;
      expectedHosts = [hostname "v"];
      daemonStateHosts = [hostname];
      silentHostWindowOverrides.v = 86400;
    };

    hostMetrics = {
      enable = true;
      systemdUnits = [
        "alloy.service"
        "auditd.service"
        "cadvisor.service"
        "dagu.service"
        "dolt-beads.service"
        "grafana.service"
        "harmonia.service"
        "nginx.service"
        "podman-esphome.service"
        "podman-frigate.service"
        "podman-home-assistant.service"
        "podman-mosquitto.service"
        "podman-omada.service"
        "prometheus-snmp-exporter.service"
        "sshd.service"
        "systemd-networkd.service"
        "systemd-resolved.service"
        "tailscaled.service"
        "victorialogs.service"
        "victoriametrics.service"
        "victoriatraces.service"
      ];
    };

    externalHeartbeat = {
      enable = true;
      hostPassageEntry = "hosts/${hostname}/external-heartbeat/host-url";
      grafana.passageEntry = "hosts/${hostname}/external-heartbeat/grafana-url";
    };

    smartd = {
      enable = true;
      desktopNotify = false;
      metricsCollector = "victoriametrics";
    };
  };

  # Audit directory rules need their targets before Podman starts the container.
  systemd.tmpfiles.rules = ["d ${homeAssistantConfigDir} :0755 :root :root - -"];

  services.nginx.virtualHosts =
    lib.genAttrs (map (name: "${name}.kube-stack.org") ["dagu" "grafana" "logs" "metrics"]) (_: {
      extraConfig = ''
        allow 127.0.0.0/8;
        allow ::1;
        allow 100.64.0.0/10;
        allow fd7a:115c:a1e0::/48;
        deny all;
      '';
    })
    // {
      # Falcon's ingress filter limits this write-only listener to loopback and Tailscale.
      audit-ingest = {
        listen = [
          {
            addr = "0.0.0.0";
            port = 19428;
          }
        ];
        locations."/".return = "404";
        locations."= /insert/loki/api/v1/push" = {
          proxyPass = "http://${config.services.victorialogs.listenAddress}/insert/loki/api/v1/push";
          extraConfig = ''
            proxy_set_header AccountID 1;
            proxy_set_header ProjectID 0;
          '';
        };
      };
    };

  services.matterjs-server.extraArgs = ["--primary-interface=enp1s0"];

  # Keep Nix builds from starving other services.
  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    settings = {
      max-jobs = 2;
      cores = 4;
    };
  };

  zramSwap.enable = true;
}
