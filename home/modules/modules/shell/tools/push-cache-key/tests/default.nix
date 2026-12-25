{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  disabled = home.extendModules {
    modules = [{modules.shell.tools.push-cache-key.enable = lib.mkForce false;}];
  };
  enabled = home.extendModules {
    modules = [
      {
        modules.shell.tools.push-cache-key = {
          enable = lib.mkForce true;
          keyFile = "/build/home/.ssh/cache-upload_ed25519";
          passagePackage = fake "passage";
        };
      }
    ];
  };
  initPkg = pkgs: cfg: lib.findFirst (p: (p.pname or p.name or "") == "push-cache-key-init") null cfg.home.packages;
  fake = name: pkgs.writeShellScriptBin name (builtins.readFile (./fake + "/${name}.sh"));
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-installs-activation = enabled.config.home.activation ? push-cache-key;
    disabled-removes-activation = !(disabled.config.home.activation ? push-cache-key);
    disabled-removes-package = initPkg pkgs disabled.config == null;
    enabled-starts-cache-agent = enabled.config.systemd.user.services.cache-upload-agent.Install.WantedBy == ["default.target"];
    disabled-removes-cache-agent = !(disabled.config.systemd.user.services ? cache-upload-agent);
    default-agent-unchanged = enabled.config.home.sessionVariables.SSH_AUTH_SOCK == disabled.config.home.sessionVariables.SSH_AUTH_SOCK;
  };

  checks.behavior =
    pkgs.runCommand "push-cache-key-behavior" {
      nativeBuildInputs = [
        (initPkg pkgs enabled.config)
        pkgs.openssh
      ];
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
