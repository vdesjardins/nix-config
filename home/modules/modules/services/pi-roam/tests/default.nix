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
  policy = flake.nixosConfigurations.v.config.environment.etc."pi/pi.json";
  otherLinuxHosts = removeAttrs flake.nixosConfigurations ["v"];
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    desktop-enabled = home.modules.services.pi-roam.enable;
    terminal-pi-still-enabled = home.modules.ai.agents.pi.enable;
    service-is-local = unit.Service.ExecStart == ["${lib.getExe roam} server --pi desktop --host 127.0.0.1 --port 8800"];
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
  checks.cli = pkgs.runCommand "pi-roam-desktop-cli" {nativeBuildInputs = [roam];} ''
    pi-roam --help > help
    grep -q 'Run the Pi.s server in the foreground' help
    grep -q -- '--host <address>' help
    grep -q -- '--port <n>' help
    touch "$out"
  '';
}
