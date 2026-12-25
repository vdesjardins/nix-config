{lib, ...}: {
  home = {
    username = "vince";
    homeDirectory = "/Users/vince";
    stateVersion = "23.11";
  };

  modules.shell.tools.atuin.sync.enable = true;

  # Thin client: ghostty is the only terminal; heavy development runs on v.
  modules.desktop.terminal.alacritty.enable = lib.mkForce false;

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
