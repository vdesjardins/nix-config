{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.miryoku-kanata;
  driver = pkgs.kanata.darwinDriver;
  managerApp = "/Applications/.Karabiner-VirtualHIDDevice-Manager.app";
  managerBin = "${managerApp}/Contents/MacOS/Karabiner-VirtualHIDDevice-Manager";
  daemonBin = "${driver}/Library/Application Support/org.pqrs/Karabiner-DriverKit-VirtualHIDDevice/Applications/Karabiner-VirtualHIDDevice-Daemon.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Daemon";
in {
  options.services.miryoku-kanata = {
    enable = lib.mkEnableOption "the Miryoku Kanata LaunchDaemon (after manual HID and permissions testing)";
    driver.enable = lib.mkEnableOption "the Karabiner VirtualHIDDevice DriverKit driver and companion daemon for Kanata";
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      services.miryoku-kanata.driver.enable = lib.mkDefault true;

      launchd.daemons.miryoku-kanata.serviceConfig = {
        Label = "org.nixos.miryoku-kanata";
        # Invoke kanata directly (not via /bin/sh) so macOS TCC matches this binary.
        ProgramArguments = [
          (lib.getExe pkgs.kanata)
          "--release-grab-on-lock"
          "--cfg"
          "${../../../../home/modules/modules/darwin/kanata/kanata.kbd}"
        ];
        # Started by miryoku-kanata-boot after /nix/store mounts; emergency exit stays stopped.
        RunAtLoad = false;
        KeepAlive = false;
        StandardOutPath = "/var/log/miryoku-kanata.log";
        StandardErrorPath = "/var/log/miryoku-kanata.log";
      };

      launchd.daemons.miryoku-kanata-boot.serviceConfig = {
        Label = "org.nixos.miryoku-kanata-boot";
        ProgramArguments = [
          "/bin/sh"
          "-c"
          ''/bin/wait4path /nix/store && /bin/wait4path "/Library/Application Support/org.pqrs/tmp/rootonly" && exec /bin/launchctl kickstart system/org.nixos.miryoku-kanata''
        ];
        RunAtLoad = true;
        KeepAlive = false;
        StandardOutPath = "/var/log/miryoku-kanata-boot.log";
        StandardErrorPath = "/var/log/miryoku-kanata-boot.log";
      };
    })

    (lib.mkIf cfg.driver.enable {
      assertions = [
        {
          assertion = !config.services.karabiner-elements.enable;
          message = "services.miryoku-kanata.driver conflicts with services.karabiner-elements; disable Karabiner-Elements first.";
        }
      ];

      # DriverKit host apps must live as real bundles directly in /Applications
      # (not /nix/store symlinks or nested hidden directories) for macOS Driver Extensions.
      system.activationScripts.preActivation.text = lib.mkAfter ''
        if [ -e "${managerApp}" ]; then
          chmod -R u+w "${managerApp}"
          rm -rf "${managerApp}"
        fi
        cp -R "${driver}/Applications/.Karabiner-VirtualHIDDevice-Manager.app" "${managerApp}"
      '';

      launchd.daemons.miryoku-kanata-vhid-manager.serviceConfig = {
        Label = "org.nixos.miryoku-kanata-vhid-manager";
        ProgramArguments = [
          managerBin
          "activate"
        ];
        RunAtLoad = true;
        KeepAlive = false;
        StandardOutPath = "/var/log/miryoku-kanata-vhid-manager.log";
        StandardErrorPath = "/var/log/miryoku-kanata-vhid-manager.log";
      };

      launchd.daemons.miryoku-kanata-vhid-daemon.serviceConfig = {
        Label = "org.nixos.miryoku-kanata-vhid-daemon";
        # Wait for /nix/store at boot so launchd does not fail with ENOENT before mount.
        ProgramArguments = [
          "/bin/sh"
          "-c"
          ''/bin/wait4path /nix/store && exec "${daemonBin}"''
        ];
        ProcessType = "Interactive";
        RunAtLoad = true;
        KeepAlive = true;
        StandardOutPath = "/var/log/miryoku-kanata-vhid-daemon.log";
        StandardErrorPath = "/var/log/miryoku-kanata-vhid-daemon.log";
      };
    })
  ];
}
