{
  programs.gnupg.agent = {
    enable = true;
    # Conflicts with Home Manager's yubikey-agent setting SSH_AUTH_SOCK.
    enableSSHSupport = false;
  };
}
