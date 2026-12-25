{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  disabled = home.extendModules {
    modules = [{modules.shell.tools.automation-ssh.enable = lib.mkForce false;}];
  };
  enabled = home.extendModules {
    modules = [{modules.shell.tools.automation-ssh.enable = lib.mkForce true;}];
  };
  findTool = cfg: lib.findFirst (p: (p.pname or p.name or "") == "automation-ssh") null cfg.home.packages;
  tool = findTool enabled.config;
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "automation-ssh";
    module = ../default.nix;
    optionPath = ["modules" "shell" "tools" "automation-ssh"];
  };
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    agent-starts-with-user-manager = enabled.config.systemd.user.services.automation-ssh-agent.Install.WantedBy == ["default.target"];
    disabled-removes-agent = !(disabled.config.systemd.user.services ? automation-ssh-agent);
    disabled-removes-client = findTool disabled.config == null;
    preserves-default-agent = enabled.config.home.sessionVariables.SSH_AUTH_SOCK == disabled.config.home.sessionVariables.SSH_AUTH_SOCK;
  };
  checks.behavior =
    pkgs.runCommand "automation-ssh-behavior" {
      nativeBuildInputs = [tool pkgs.openssh pkgs.jq pkgs.util-linux];
    } ''
      test -x ${lib.getExe pkgs.lxqt.lxqt-openssh-askpass}
      export source=${../automation-ssh.sh}
      bash ${./behavior.sh}
      touch $out
    '';
}
