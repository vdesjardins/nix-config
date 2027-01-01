{...}: let
  username = "vince";
  hostname = "v";
  unattendedIdentity = "/home/${username}/.config/passage/identities/unattended.agekey";
  mcpIdentity = "/home/${username}/.config/passage/identities/mcp.agekey";
  backupEntries = name:
    map (key: "hosts/${hostname}/backups/${name}/${key}") ["restic" "b2.key-id" "b2.key" "healthchecks-url"];
in {
  imports = [
    ../../shared.nix
    ../../nix.nix
    ../../desktop.nix
    ../../tailscale.nix
    ../hardware/v.nix
    ../shared
    ../shared/boot.nix
    ../shared/networking.nix
    ../shared/debugging.nix
    ../shared/auditd
    ../shared/hang-capture
    ../shared/smartd
    ../shared/desktop.nix
    ../shared/amd.nix
    ../shared/wayland.nix
    ../shared/greetd.nix
    ../shared/pipewire.nix
    ../shared/printing.nix
    ../shared/gaming.nix
    ../shared/wifi.nix
    ../shared/otel-relay
    ../shared/unit-health
    ./services.nix
    (../users + "/${username}.nix")
  ];

  system.stateVersion = "24.11";

  networking.hostName = hostname;

  # Pi Roam rejects symlinked device policy files.
  environment.etc."pi/pi.json" = {
    source = ../../../../home/modules/modules/services/pi-roam/device-policy.json;
    mode = "0444";
    user = "root";
    group = "root";
  };

  # Avoid waiting for wired DHCP during workstation boot, which stalls
  # graphical.target and greetd's Type=idle timeout. tailscaled is the only
  # system consumer of network-online.target on host v and rebinds on LinkChange.
  systemd.network.wait-online.enable = false;

  # Blank the text console when tuigreet is left idle.
  boot.kernelParams = ["consoleblank=300"];
  boot.loader.timeout = 1;

  # Keep images on the docker subvolume, out of /home. The daemon runs as the
  # user, so it needs to traverse the root-owned mount point.
  virtualisation.docker.rootless.daemon.settings.data-root = "/var/lib/docker/${username}";
  systemd.tmpfiles.rules = [
    "z /var/lib/docker 0711 root root -"
    "d /var/lib/docker/${username} 0700 ${username} ${username} -"
  ];

  # Serial access for flashing ESPHome boards over USB.
  users.users.${username}.extraGroups = ["dialout"];

  modules = {
    auditd = {
      enable = true;
      shipTo = "http://falcon.cerberus-pollux.ts.net:19428/insert/loki/api/v1/push";
      rotation = {
        maxFileSizeMiB = 8;
        files = 7;
        calendar = "daily";
      };
    };
    hangCapture.enable = true;
    smartd = {
      enable = true;
      metricsCollector = "alloy";
    };
    otelRelay.enable = true;

    # Units whose absence the user would miss. Every other unit is still
    # reported when it fails or restarts repeatedly.
    unitHealth = {
      enable = true;
      user = username;
      criticalUnits = {
        system = [
          "auditd.service"
          "smartd.service"
          "sshd.service"
          "systemd-networkd.service"
          "systemd-resolved.service"
          "tailscaled.service"
        ];
        user = [
          "automation-ssh-agent.service"
          "google-drive.service"
          "openclaw-gateway.service"
          "rex.service"
          "spotifyd.service"
          "syncthing.service"
        ];
      };
      userTimers = {
        "keepassxc-auto-commit-periodic.timer" = 3600;
        "restic-backups-bookmarks.timer" = 129600;
        "restic-backups-repwise.timer" = 129600;
      };
      spotifyConnectUnits = ["spotifyd.service"];
      secretChecks = {
        backups = {
          identityFile = unattendedIdentity;
          entries = backupEntries "bookmarks" ++ backupEntries "repwise";
        };
        mcp = {
          identityFile = mcpIdentity;
          entries = map (entry: "hosts/${hostname}/mcp/${entry}") [
            "github/token"
            "grafana/service-account-token"
            "home-assistant/token"
          ];
        };
      };
    };
  };

  # Prevent D3cold on the ASMedia ASM4242 USB4/PCIe bridge (0000:17:00.0),
  # which failed to resume after 65.5s during the 2026-12-20 amdgpu hang.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x1b21", ATTR{device}=="0x2421", ATTR{d3cold_allowed}="0"
  '';

  programs = {
    # Provide the Xfconf D-Bus service for Home Manager's Thunar settings.
    xfconf.enable = true;

    # Permit private, unprivileged FUSE mounts (e.g. vince's Google Drive).
    fuse.enable = true;

    # Open TCP/UDP port 53317 for LocalSend LAN discovery and file transfer.
    localsend.enable = true;
  };

  fileSystems = {
    "/".options = ["compress=zstd"];
    "/home".options = ["compress=zstd" "noatime"];
    "/nix".options = ["compress=zstd" "noatime"];
    "/swap".options = ["noatime"];
    "/home/vince/.local/share/Steam".options = ["compress=zstd" "noatime"];
    "/home/vince/.cache".options = ["compress=zstd" "noatime"];
    "/home/vince/.ollama".options = ["compress=zstd" "noatime"];
    "/var/lib/docker".options = ["compress=zstd" "noatime"];
  };

  swapDevices = [{device = "/swap/swapfile";}];
  zramSwap.enable = true;

  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = ["/"];
  };
}
