{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "pi-roam";
    module = ../default.nix;
    optionPath = ["modules" "services" "pi-roam"];
    explicitDeps = [];
  };
  roam = flake.packages.${system}.pi-roam;
  home = flake.homeConfigurations."vince@v".config;
  unit = home.systemd.user.services.pi-roam;
  launcher = builtins.head (lib.splitString " " (builtins.head unit.Service.ExecStart));
  policy = flake.nixosConfigurations.v.config.environment.etc."pi/pi.json";
  otherLinuxHosts = removeAttrs flake.nixosConfigurations ["v"];
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    desktop-enabled = home.modules.services.pi-roam.enable;
    terminal-pi-still-enabled = home.modules.ai.agents.pi.enable;
    service-uses-restored-state =
      home.modules.services.pi-roam.sandbox.enable
      && home.modules.services.pi-roam.sandbox.stateDirectoryName == "pi-roam-restored"
      && lib.hasSuffix "/bin/pi-roam-isolated" launcher
      && unit.Service.ExecStart == ["${launcher} %h/.local/state/pi-roam-restored %t/pi-roam ${../device-policy.json}"];
    private-runtime = unit.Service.RuntimeDirectory == "pi-roam" && unit.Service.RuntimeDirectoryMode == "0700";
    owner-link-not-logged = unit.Service.StandardOutput == "null" && unit.Service.StandardError == "null";
    autostart-with-private-files = unit.Install.WantedBy == ["default.target"] && unit.Service.UMask == "0077";
    service-requires-policy = unit.Service.ExecStartPre == "${lib.getExe' pkgs.diffutils "cmp"} -s /etc/pi/pi.json ${../device-policy.json}";
    policy-is-root-owned-copy = policy.mode == "0444" && policy.user == "root" && policy.group == "root";
    policy-is-restrictive =
      builtins.fromJSON (builtins.readFile policy.source)
      == {
        plugins = {
          deny = ["pi.radius" "pi.ports"];
          allowSources = [];
          ownFolder = false;
        };
      };
    policy-only-on-v = lib.all (other: !(other.config.environment.etc ? "pi/pi.json")) (lib.attrValues otherLinuxHosts);
  };
  checks.isolated-launcher = pkgs.runCommand "pi-roam-isolated-launcher" {nativeBuildInputs = [pkgs.bash];} ''
    bash -n ${../isolated.sh}
    mkdir -m 700 state runtime state/home state/config
    ln -s "$PWD/state" alias
    if ${launcher} "$PWD/alias" "$PWD/runtime" ${../device-policy.json} 2> error; then
      exit 1
    fi
    grep -q 'without symlinks' error
    rm -r state/config
    if ${launcher} "$PWD/state" "$PWD/runtime" ${../device-policy.json} 2> error; then
      exit 1
    fi
    grep -q 'without symlinks' error
    test -z "$(ls -A runtime)"
    touch "$out"
  '';
  checks.cli = pkgs.runCommand "pi-roam-desktop-cli" {nativeBuildInputs = [roam];} ''
    pi-roam --help > help
    grep -q 'Run the Pi.s server in the foreground' help
    grep -q -- '--host <address>' help
    grep -q -- '--port <n>' help
    touch "$out"
  '';
}
