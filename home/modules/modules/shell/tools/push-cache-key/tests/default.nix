{
  flake,
  lib,
  pkgs,
  system,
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
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "push-cache-key";
    module = ../default.nix;
    optionPath = ["modules" "shell" "tools" "push-cache-key"];
    explicitDeps = [../../automation-ssh/default.nix];
  };
  fake = name: pkgs.writeShellScriptBin name (builtins.readFile (./fake + "/${name}.sh"));
in {
  systems = ["x86_64-linux"];

  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    enabled-installs-activation = enabled.config.home.activation ? push-cache-key;
    disabled-removes-activation = !(disabled.config.home.activation ? push-cache-key);
    disabled-removes-package = initPkg pkgs disabled.config == null;
    enabled-registers-cache-key = enabled.config.modules.shell.tools.automation-ssh.identities.cache-upload.keyFile == "/build/home/.ssh/cache-upload_ed25519";
    disabled-unregisters-cache-key = !(disabled.config.modules.shell.tools.automation-ssh.identities ? cache-upload);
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
