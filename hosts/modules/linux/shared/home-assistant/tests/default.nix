{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  host =
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../default.nix
        {
          system.stateVersion = "24.11";
          nixpkgs.pkgs = pkgs;
          networking.hostName = "falcon";
          time.timeZone = "UTC";
        }
      ];
    }).config;

  inherit (host.virtualisation.oci-containers.containers.home-assistant) volumes;
  mountedReadOnly = target: lib.any (lib.hasSuffix ":${target}:ro") volumes;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    state-dir-stays-writable = lib.elem "/data/home-assistant/config:/config" volumes;
    configuration-is-declared = mountedReadOnly "/config/configuration.yaml";
    packages-are-declared = mountedReadOnly "/config/packages";
    dashboards-are-declared = mountedReadOnly "/config/dashboards";
  };

  checks.config =
    pkgs.runCommand "home-assistant-config-test" {
      nativeBuildInputs = [(pkgs.python3.withPackages (p: [p.jinja2 p.pyyaml]))];
    } ''
      PYTHONDONTWRITEBYTECODE=1 python3 ${./check_config.py} ${../config} ${../../lib/climate-units.json} ${../../esphome/devices/epaper-panel.yaml}
      touch $out
    '';
}
