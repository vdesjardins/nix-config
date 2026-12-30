{lib, ...}: {
  home = {
    username = "vince";
    homeDirectory = "/Users/vince";
    stateVersion = "23.11";
  };

  modules = {
    shell.tools = {
      atuin.sync.enable = true;
      rex = {
        enable = true;
        hosts = {
          v = ["ssh://vince@v.cerberus-pollux.ts.net"];
          falcon = ["ssh://admin@falcon.cerberus-pollux.ts.net"];
        };
        server.tailscale = {
          enable = true;
          hostname = "rex-dev-mac";
          allowTailnetMembers = true;
          advertiseTags = ["tag:rex-dev-mac"];
        };
      };
    };
    darwin.kanata.enable = true;
    desktop.terminal = {
      alacritty.enable = lib.mkForce false;
      rex-client.enable = true;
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
