{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  herdrApp = config.modules.ai.agents.herdr-app.package;
in {
  home = {
    username = "vince";
    homeDirectory = "/Users/vince";
    stateVersion = "23.11";
  };

  home.packages = [rex];
  modules = {
    ai.agents.herdr-app.enable = true;
    shell.tools.atuin.sync.enable = true;
    desktop.terminal.alacritty.enable = lib.mkForce false;
  };

  launchd.agents.rex = {
    enable = true;
    config = {
      # Remote clients reach the default owner-only socket via OpenSSH, not TCP.
      ProgramArguments = [(lib.getExe' rex "rex") "server" "run" "--socket-mode" "0600"];
      EnvironmentVariables.PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      KeepAlive = true;
    };
  };

  launchd.agents.herdr-app = {
    enable = true;
    config = {
      ProgramArguments = ["/usr/bin/open" "-a" "${herdrApp}/Applications/Herdr.app"];
      RunAtLoad = true;
    };
  };

  roles = {
    common.enable = true;
    darwin.enable = true;
    security.enable = true;
    vaults.enable = true;
    utils.enable = true;
    nixpkgs.enable = true;

    desktop = {
      browsers.enable = true;
      darwin.enable = true;
    };
  };
}
