{...}: let
  username = "vince";
  hostname = "dev-mac";
in {
  system.stateVersion = 5;
  ids.gids.nixbld = 30000;

  system.primaryUser = username;

  homebrew.casks = [
    "alt-tab"
    "bitwarden"
    "firefox"
    "ghostty"
    "google-chrome"
    "google-drive"
    "maccy"
    "middleclick"
    "stats"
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

  imports = [
    ../../tailscale.nix
    ../shared
    (../users + "/${username}.nix")
  ];

  users.knownUsers = [username];
}
