{...}: let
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
    ../users/admin.nix
    (../users + "/${username}.nix")
  ];

  system.stateVersion = "24.11";

  networking.hostName = hostname;

  networking.firewall.enable = false;

  modules = {
    atuinServer.enable = true;
    esphome.enable = true;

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
