{
  flake,
  lib,
  ...
}: let
  host = flake.darwinConfigurations.dev-mac;
  driverOnly = host.extendModules {
    modules = [
      {
        services.miryoku-kanata.enable = lib.mkForce false;
        services.miryoku-kanata.driver.enable = lib.mkForce true;
      }
    ];
  };
  enabled = host;
  disabled = host.extendModules {
    modules = [
      {
        services.miryoku-kanata.enable = lib.mkForce false;
        services.miryoku-kanata.driver.enable = lib.mkForce false;
      }
    ];
  };
  conflict = driverOnly.extendModules {modules = [{services.karabiner-elements.enable = lib.mkForce true;}];};
  daemon = enabled.config.launchd.daemons.miryoku-kanata.serviceConfig;
  bootDaemon = enabled.config.launchd.daemons.miryoku-kanata-boot.serviceConfig;
  vhidDaemon = driverOnly.config.launchd.daemons.miryoku-kanata-vhid-daemon.serviceConfig;
  vhidManager = driverOnly.config.launchd.daemons.miryoku-kanata-vhid-manager.serviceConfig;
  layout = ../../../../../home/modules/modules/darwin/kanata/kanata.kbd;
in {
  systems = ["aarch64-darwin"];
  assertions = {
    enabledOnDevMac =
      (host.config.launchd.daemons ? miryoku-kanata)
      && (host.config.launchd.daemons ? miryoku-kanata-boot)
      && (host.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && (host.config.launchd.daemons ? miryoku-kanata-vhid-manager);
    driverOnlyDoesNotStartKanata =
      !(driverOnly.config.launchd.daemons ? miryoku-kanata)
      && !(driverOnly.config.launchd.daemons ? miryoku-kanata-boot)
      && (driverOnly.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && (driverOnly.config.launchd.daemons ? miryoku-kanata-vhid-manager);
    enableBringsUpDriver =
      enabled.config.services.miryoku-kanata.driver.enable
      && (enabled.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && (enabled.config.launchd.daemons ? miryoku-kanata-vhid-manager);
    cleanDisable =
      !(disabled.config.launchd.daemons ? miryoku-kanata)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-boot)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-vhid-manager);
    driverUsesPinnedKanataDriver =
      lib.hasInfix (builtins.unsafeDiscardStringContext "${driverOnly.pkgs.kanata.darwinDriver}/") (builtins.unsafeDiscardStringContext (lib.last vhidDaemon.ProgramArguments))
      && lib.hasInfix "/bin/wait4path /nix/store" (builtins.unsafeDiscardStringContext (lib.last vhidDaemon.ProgramArguments))
      && vhidDaemon.KeepAlive
      && vhidManager.RunAtLoad
      && !vhidManager.KeepAlive;
    driverConflictsWithKarabinerElements =
      builtins.any (a: !a.assertion && lib.hasInfix "services.karabiner-elements" a.message) conflict.config.assertions;
    runsPinnedLayout =
      daemon.ProgramArguments
      == [
        (lib.getExe enabled.pkgs.kanata)
        "--release-grab-on-lock"
        "--cfg"
        "${layout}"
      ];
    emergencyExitStaysStopped =
      !daemon.RunAtLoad
      && !daemon.KeepAlive
      && bootDaemon.RunAtLoad
      && !bootDaemon.KeepAlive
      && lib.hasInfix "org.nixos.miryoku-kanata" (lib.last bootDaemon.ProgramArguments);
  };
}
