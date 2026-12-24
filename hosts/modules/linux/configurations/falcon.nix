{lib, ...}: let
  username = "admin";
  hostname = "falcon";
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
    ../shared/harmonia.nix
    ../shared/dagu
    ../shared/atuin
    ../shared/dolt-beads
    ../shared/omada-controller.nix
    ../shared/it-tools.nix
    ../shared/frigate.nix
    ../shared/home-assistant.nix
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
            meta l4proto { tcp, udp } th dport { 10514, 10516 } counter drop
            iifname != "tailscale0" tcp dport 10428 counter drop
          }
        '';
      };
    };
  };

  # Do not start wildcard listeners if the ingress filter failed to load.
  systemd.services = lib.genAttrs ["alloy" "victoriatraces"] (_: {
    bindsTo = ["nftables.service"];
    after = ["nftables.service"];
  });

  modules = {
    atuinServer.enable = true;
    esphome.enable = true;
    availabilityProbes.enable = true;

    hostMetrics = {
      enable = true;
      systemdUnits = [
        "alloy.service"
        "cadvisor.service"
        "dagu.service"
        "dolt-beads.service"
        "grafana.service"
        "harmonia.service"
        "nginx.service"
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
      discordWebhookPassageEntry = "hosts/${hostname}/smartd/discord-webhook";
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
