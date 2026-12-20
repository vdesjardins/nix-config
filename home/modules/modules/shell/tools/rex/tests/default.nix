{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withoutRex = extend {modules.shell.tools.rex.enable = lib.mkForce false;};
in {
  systems = ["x86_64-linux"];
  assertions = {
    rexEnabled = cfg.programs.rex.enable && cfg.services.rex.enable;
    rexUserServiceConfigured = cfg.systemd.user.services ? rex;
    rexConfigManaged = cfg.xdg.configFile ? "rex/init.lua";
    rexUsesLocalSocketOnly = cfg.services.rex.extraListen == [] && !cfg.services.rex.allowAnonymous;
    rexTailscaleConfigured =
      cfg.services.rex.tailscale.enable
      && cfg.services.rex.tailscale.hostname == "rex-v"
      && !cfg.services.rex.tailscale.allowTailnetMembers
      && cfg.services.rex.tailscale.authKeyFile == null;
    disablingRexRemovesProgramAndService =
      !withoutRex.programs.rex.enable
      && !withoutRex.services.rex.enable
      && !withoutRex.services.rex.tailscale.enable
      && !(withoutRex.systemd.user.services ? rex)
      && !(withoutRex.xdg.configFile ? "rex/init.lua");
  };
  checks.rexBinaryAndConfig = pkgs.runCommand "rex-binary-and-config-check" {} ''
    ${lib.getExe cfg.programs.rex.package} version >/dev/null
    REX_CONFIG=${cfg.xdg.configFile."rex/init.lua".source} ${lib.getExe cfg.programs.rex.package} config check >/dev/null
    grep -q 'rex.bind("ctrl+space>z", "pane.zoom")' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("ctrl+space>v", "pane.split", { direction = "right" })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+h", "pane.resize", { direction = "left", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+j", "pane.resize", { direction = "down", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+k", "pane.resize", { direction = "up", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+l", "pane.resize", { direction = "right", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    touch "$out"
  '';
}
