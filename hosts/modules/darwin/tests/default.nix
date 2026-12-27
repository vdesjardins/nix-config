{
  flake,
  lib,
  ...
}: let
  devMacCfg = flake.darwinConfigurations.dev-mac.config;
  workMacCfg = flake.darwinConfigurations.FCV4TW0H2P.config;

  devMacPowerScript = devMacCfg.system.activationScripts.power.text;
  workMacPowerScript = workMacCfg.system.activationScripts.power.text;
in {
  systems = ["aarch64-darwin"];

  assertions = {
    dev-mac-power-sets-ac-no-sleep =
      lib.hasInfix
      "/usr/bin/pmset -c sleep 0 displaysleep 10 womp 1 tcpkeepalive 1 powernap 1"
      devMacPowerScript;
    dev-mac-power-leaves-battery-untouched =
      !(lib.hasInfix "pmset -b" devMacPowerScript)
      && !(lib.hasInfix "pmset -a" devMacPowerScript);
    dev-mac-power-avoids-disablesleep =
      !(lib.hasInfix "disablesleep" devMacPowerScript);
    dev-mac-power-avoids-global-systemsetup =
      devMacCfg.power.sleep.computer
      == null
      && devMacCfg.power.sleep.display == null
      && !(lib.hasInfix "systemsetup" devMacPowerScript);
    dev-mac-tailscale-enabled = devMacCfg.services.tailscale.enable;
    work-mac-power-unchanged = !(lib.hasInfix "pmset" workMacPowerScript);
  };
}
