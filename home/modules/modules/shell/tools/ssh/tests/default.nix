{
  flake,
  lib,
  pkgs,
  ...
}: let
  home =
    flake.homeConfigurations.${
      if pkgs.stdenv.hostPlatform.isDarwin
      then "vince@dev-mac"
      else "vince@v"
    };
  disabled = home.extendModules {
    modules = [{modules.shell.tools.ssh.enable = lib.mkForce false;}];
  };
  sshConfig = pkgs.writeText "ssh_config" home.config.home.file.".ssh/config".text;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    harness-enables-ssh = home.config.modules.shell.tools.ssh.enable;
    disabled-removes-ssh-config =
      !disabled.config.programs.ssh.enable
      && !(disabled.config.home.file ? ".ssh/config");
  };

  checks.pinned-host-key =
    pkgs.runCommand "ssh-pinned-host-key" {
      nativeBuildInputs = [pkgs.openssh];
    } ''
      line=$(grep -E '^ *UserKnownHostsFile ' ${sshConfig})
      read -r _ mutable pinned <<<"$line"
      test -n "$mutable"
      ssh-keygen -F falcon.cerberus-pollux.ts.net -f "$pinned"
      touch $out
    '';
}
