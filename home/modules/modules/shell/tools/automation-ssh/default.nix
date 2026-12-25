{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.automation-ssh;
  inherit (lib) mkIf mkOption types;
  socket = "automation-ssh-agent/agent.sock";
  manifest = pkgs.writeText "automation-ssh-identities.json" (builtins.toJSON cfg.identities);
  tool = pkgs.writeShellApplication {
    name = "automation-ssh";
    runtimeInputs = [pkgs.coreutils pkgs.gawk pkgs.jq pkgs.libnotify pkgs.openssh pkgs.systemd pkgs.util-linux];
    text = ''
      manifest=${manifest}
      socket_suffix=${socket}
      askpass=${lib.getExe pkgs.lxqt.lxqt-openssh-askpass}
      ${builtins.readFile ./automation-ssh.sh}
    '';
  };
in {
  options.modules.shell.tools.automation-ssh = {
    enable = lib.mkEnableOption "the shared OpenSSH agent for software automation keys";
    identities = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          keyFile = mkOption {
            type = types.str;
            description = "Absolute runtime path to the encrypted OpenSSH private key.";
          };
        };
      });
      default = {};
      description = "Named software SSH identities available for background unlock requests.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    assertions =
      lib.mapAttrsToList (name: identity: {
        assertion = builtins.match "[a-z0-9][a-z0-9-]*" name != null && lib.hasPrefix "/" identity.keyFile;
        message = "Automation SSH identity ${name} needs a lowercase name and an absolute key path.";
      })
      cfg.identities;
    home.packages = [tool];
    systemd.user.services = {
      automation-ssh-agent = {
        Unit.Description = "Shared SSH agent for software automation";
        Service = {
          ExecStart = "${lib.getExe' pkgs.openssh "ssh-agent"} -D -a %t/${socket}";
          RuntimeDirectory = "automation-ssh-agent";
          RuntimeDirectoryMode = "0700";
          RestrictAddressFamilies = "AF_UNIX";
          NoNewPrivileges = true;
        };
        Install.WantedBy = ["default.target"];
      };
      "automation-ssh-unlock@" = {
        Unit = {
          Description = "Unlock automation SSH identity %i";
          Requires = ["automation-ssh-agent.service"];
          After = ["automation-ssh-agent.service"];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe tool} prompt %i";
          TimeoutStartSec = "5min";
          NoNewPrivileges = true;
        };
      };
    };
  };
}
