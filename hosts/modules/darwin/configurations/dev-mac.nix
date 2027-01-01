{lib, ...}: let
  username = "vince";
  hostname = "dev-mac";
in {
  system = {
    stateVersion = 5;
    primaryUser = username;

    # nix-darwin's power.sleep.* wraps systemsetup, which cannot target AC power
    # independently of battery. Use pmset -c (charger only) so dev-mac stays
    # awake and reachable over Tailscale/SSH on AC while battery sleep stays
    # untouched, and avoid disablesleep (which blocks battery sleep too).
    # Clamshell caveat: dev-mac is a MacBook Pro; with the lid closed on AC it
    # only stays awake with an external display or an active caffeinate assertion.
    activationScripts.power.text = lib.mkAfter ''
      /usr/bin/pmset -c sleep 0 displaysleep 10 womp 1 tcpkeepalive 1 powernap 1
    '';
  };
  ids.gids.nixbld = 30000;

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
    "anomalyco/tap/switchblade"
  ];

  networking.hostName = hostname;

  services.miryoku-kanata.enable = true;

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
    ../kanata
    ../shared
    (../users + "/${username}.nix")
  ];

  users.knownUsers = [username];
}
