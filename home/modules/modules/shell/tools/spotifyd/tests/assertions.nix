{
  flake,
  homeName,
}: let
  lib = flake.inputs.nixpkgs.lib;
  home = flake.homeConfigurations.${homeName};
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  disabled = extend {modules.shell.tools.spotifyd.enable = lib.mkForce false;};
  noWait = extend {modules.shell.tools.spotifyd.waitForNetwork = lib.mkForce false;};
  service = c: c.systemd.user.services.spotifyd.Service or {};
  checks = service cfg;
in {
  enabledByRole = cfg.modules.shell.tools.spotifyd.enable && cfg.services.spotifyd.enable;
  settingsUnchanged = cfg.services.spotifyd.settings == {};
  waitIsBounded = lib.any (command: lib.hasInfix "--timeout=60" command && lib.hasInfix "--ipv4" command && lib.hasInfix "--operational-state=routable" command) (checks.ExecStartPre or []);
  startupTimeout = (checks.TimeoutStartSec or null) == 75;
  failedWaitRetries = (checks.Restart or null) == "always";
  waitCanBeDisabled = ((service noWait).ExecStartPre or []) == [];
  moduleCanBeDisabled = !disabled.services.spotifyd.enable && ((service disabled).ExecStartPre or []) == [];
}
