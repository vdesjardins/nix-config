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
          signingKey = {
            name = lib.mkForce "cache-upload-test";
            file = "/build/home/.config/push-cache/signing-key";
          };
        };
      }
    ];
  };
  pkgNamed = name: cfg: lib.findFirst (p: (p.pname or p.name or "") == name) null cfg.home.packages;
  initPkg = pkgNamed "push-cache-key-init";
  signingPkg = pkgNamed "push-cache-signing-key-init";
  unnamed = home.extendModules {
    modules = [{modules.shell.tools.push-cache-key.signingKey.name = lib.mkForce null;}];
  };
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
    disabled-removes-package = initPkg disabled.config == null;
    enabled-registers-cache-key = enabled.config.modules.shell.tools.automation-ssh.identities.cache-upload.keyFile == "/build/home/.ssh/cache-upload_ed25519";
    disabled-unregisters-cache-key = !(disabled.config.modules.shell.tools.automation-ssh.identities ? cache-upload);
    disabled-removes-signing-key = !(disabled.config.home.activation ? push-cache-signing-key) && signingPkg disabled.config == null;
    unnamed-provisions-no-signing-key = !(unnamed.config.home.activation ? push-cache-signing-key) && signingPkg unnamed.config == null;
    v-provisions-signing-key = home.config.home.activation ? push-cache-signing-key;
  };

  checks.behavior =
    pkgs.runCommand "push-cache-key-behavior" {
      nativeBuildInputs = [
        (initPkg enabled.config)
        (signingPkg enabled.config)
        pkgs.openssh
      ];
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
