{
  config,
  lib,
  pkgs,
  ...
}: {
  boot = {
    consoleLogLevel = 3;
    kernelParams = [
      "quiet"
      "rd.udev.log_level=3"
    ];
  };

  security = {
    rtkit.enable = true;
    polkit.enable = true;
  };

  hardware.graphics = {
    enable = true;
    enable32Bit =
      if pkgs.stdenv.hostPlatform.isx86_64
      then true
      else false;
  };

  environment.sessionVariables = {
    TERM = "xterm-256color";
  };

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
  };

  fonts = {
    fontDir.enable = true;
  };

  environment.systemPackages = with pkgs; [
    gnumake
    neovim
    clinfo

    (writeShellScriptBin "xrandr-auto" ''
      xrandr --output Virtual-1 --auto
    '')

    gtkmm3

    # VMware on M1 doesn't support automatic resizing yet
    (writeShellScriptBin "xrandr-mbp" ''
      xrandr -s 3840x2160
      xrandr --dpi 120
    '')
  ];

  programs.dconf.enable = true;

  services = {
    blueman.enable = config.hardware.bluetooth.enable;
    pcscd.enable = true;

    # Prevent gcr-ssh-agent from overriding SSH_AUTH_SOCK.
    gnome.gcr-ssh-agent.enable = false;
  };

  networking.firewall.enable = false;

  # Run Docker rootless so that using it grants no root access.
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };

  # System users such as the greeter have no subordinate IDs to run it with.
  systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce "!@system";

  security.pam.services.swaylock = {};
  security.pam.services.hyprlock = {};
}
