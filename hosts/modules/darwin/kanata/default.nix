{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.miryoku-kanata;
  kanataBin = lib.getExe pkgs.kanata;
  kanataCfg = "${../../../../home/modules/modules/darwin/kanata/kanata.kbd}";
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
          kanataBin
          "--release-grab-on-lock"
          "--cfg"
          kanataCfg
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
        # Tie plist content to the kanata binary and layout so nix-darwin reloads this job on updates.
        EnvironmentVariables = {
          KANATA_BIN = kanataBin;
          KANATA_CFG = kanataCfg;
        };
        RunAtLoad = true;
        KeepAlive = false;
        StandardOutPath = "/var/log/miryoku-kanata-boot.log";
        StandardErrorPath = "/var/log/miryoku-kanata-boot.log";
      };

      # nix-darwin activates launchDaemons in lexicographical plist order, so
      # org.nixos.miryoku-kanata-boot.plist ('-') runs before org.nixos.miryoku-kanata.plist ('.').
      # Kickstart the boot job after launchd activation whenever the kanata plist changed.
      system.activationScripts.postActivation.text = lib.mkAfter ''
        if ! cmp -s \
          /run/current-system/Library/LaunchDaemons/org.nixos.miryoku-kanata.plist \
          /Library/LaunchDaemons/org.nixos.miryoku-kanata.plist 2>/dev/null; then
          /bin/launchctl kickstart -k system/org.nixos.miryoku-kanata-boot
        fi
      '';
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
        # Tie plist content to the DriverKit package so nix-darwin re-runs activate on driver updates.
        EnvironmentVariables = {
          KANATA_DRIVER = "${driver}";
        };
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
