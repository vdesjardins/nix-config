{...}: let
  username = "vince";
  hostname = "dev-mac";
in {
  system.stateVersion = 5;
  ids.gids.nixbld = 30000;

  system.primaryUser = username;

  homebrew.casks = [
    "Rectangle"
    "alt-tab"
    "bitwarden"
    "docker"
    "firefox"
    "flameshot"
    "google-chrome"
    "google-drive"
    "maccy"
    "middleclick"
    "stats"
    "ukelele"
    "vmware-fusion"
    "ghostty"
  ];

  networking.hostName = hostname;

  services.openssh = {
    enable = true;
    extraConfig = ''
      AllowUsers ${username}@100.112.79.13 ${username}@fd7a:115c:a1e0::4f01:4f0d
      PermitRootLogin no
      PubkeyAuthentication yes
      AuthenticationMethods publickey
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      AuthorizedKeysFile none
    '';
  };

  users.users.${username}.openssh.authorizedKeys.keys = [
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBGEcAQHWUu856GH30Mzf3RuudwYxduwpK/07v4a2YIloCgqR1rU08neMkgv+X7QPpn5OxUHxUrOp4AHcofSQ8Bs= YubiKey #8623089 PIV Slot 9a"
  ];
  modules.services.spotifyd.enable = true;
  modules.services.spotifyd.deviceName = hostname;

  imports = [
    ../../tailscale.nix
    ../shared
    ../shared/spotifyd.nix
    (../users + "/${username}.nix")
  ];

  users.knownUsers = [username];
}
