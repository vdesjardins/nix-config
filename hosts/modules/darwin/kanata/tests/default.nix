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
  bootPlist = builtins.unsafeDiscardStringContext enabled.config.environment.launchDaemons."org.nixos.miryoku-kanata-boot.plist".text;
  vhidDaemon = driverOnly.config.launchd.daemons.miryoku-kanata-vhid-daemon.serviceConfig;
  vhidManager = driverOnly.config.launchd.daemons.miryoku-kanata-vhid-manager.serviceConfig;
  vhidManagerPlist = builtins.unsafeDiscardStringContext driverOnly.config.environment.launchDaemons."org.nixos.miryoku-kanata-vhid-manager.plist".text;
  layout = ../../../../../home/modules/modules/darwin/kanata/kanata.kbd;
  kanataBin = builtins.unsafeDiscardStringContext (lib.getExe enabled.pkgs.kanata);
  kanataCfg = builtins.unsafeDiscardStringContext "${layout}";
  kanataDriver = builtins.unsafeDiscardStringContext "${driverOnly.pkgs.kanata.darwinDriver}";
  postActivationEnabled = builtins.unsafeDiscardStringContext enabled.config.system.activationScripts.postActivation.text;
  postActivationDriverOnly = builtins.unsafeDiscardStringContext driverOnly.config.system.activationScripts.postActivation.text;
  postActivationDisabled = builtins.unsafeDiscardStringContext disabled.config.system.activationScripts.postActivation.text;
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
      && (driverOnly.config.launchd.daemons ? miryoku-kanata-vhid-manager)
      && !(lib.hasInfix "org.nixos.miryoku-kanata-boot" postActivationDriverOnly);
    enableBringsUpDriver =
      enabled.config.services.miryoku-kanata.driver.enable
      && (enabled.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && (enabled.config.launchd.daemons ? miryoku-kanata-vhid-manager);
    cleanDisable =
      !(disabled.config.launchd.daemons ? miryoku-kanata)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-boot)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-vhid-daemon)
      && !(disabled.config.launchd.daemons ? miryoku-kanata-vhid-manager)
      && !(lib.hasInfix "org.nixos.miryoku-kanata-boot" postActivationDisabled);
    driverUsesPinnedKanataDriver =
      lib.hasInfix "${kanataDriver}/" (builtins.unsafeDiscardStringContext (lib.last vhidDaemon.ProgramArguments))
      && lib.hasInfix "/bin/wait4path /nix/store" (builtins.unsafeDiscardStringContext (lib.last vhidDaemon.ProgramArguments))
      && vhidDaemon.KeepAlive
      && vhidManager.RunAtLoad
      && !vhidManager.KeepAlive;
    vhidManagerPlistTracksDriver =
      vhidManager.EnvironmentVariables.KANATA_DRIVER == "${driverOnly.pkgs.kanata.darwinDriver}"
      && lib.hasInfix kanataDriver vhidManagerPlist;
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
    bootDaemonTracksKanataAndConfig =
      bootDaemon.EnvironmentVariables.KANATA_BIN == lib.getExe enabled.pkgs.kanata
      && bootDaemon.EnvironmentVariables.KANATA_CFG == "${layout}"
      && lib.hasInfix kanataBin bootPlist
      && lib.hasInfix kanataCfg bootPlist
      && lib.hasInfix "/bin/wait4path /nix/store" (lib.last bootDaemon.ProgramArguments)
      && lib.hasInfix ''/bin/wait4path "/Library/Application Support/org.pqrs/tmp/rootonly"'' (lib.last bootDaemon.ProgramArguments);
    postActivationKickstartsBootOnKanataPlistChange =
      lib.hasInfix "/run/current-system/Library/LaunchDaemons/org.nixos.miryoku-kanata.plist" postActivationEnabled
      && lib.hasInfix "/Library/LaunchDaemons/org.nixos.miryoku-kanata.plist" postActivationEnabled
      && lib.hasInfix "/bin/launchctl kickstart -k system/org.nixos.miryoku-kanata-boot" postActivationEnabled;
    emergencyExitStaysStopped =
      !daemon.RunAtLoad
      && !daemon.KeepAlive
      && bootDaemon.RunAtLoad
      && !bootDaemon.KeepAlive
      && lib.hasInfix "org.nixos.miryoku-kanata" (lib.last bootDaemon.ProgramArguments);
  };
}
