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

  daguHost =
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = {
        inputs = flake.inputs // {self = flake;};
      };
      modules = [
        ../default.nix
        ../../dagu/default.nix
        {
          system.stateVersion = "24.11";
          nixpkgs.pkgs = pkgs;
          networking.hostName = "falcon";
          time.timeZone = "UTC";
          services.dagu.enable = true;
        }
      ];
    }).config;

  homeAssistantVerifyRestore = pkgs.writeShellApplication {
    name = "home-assistant-verify-restore";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnutar
    ];
    text = builtins.readFile ../home-assistant-verify-restore.sh;
  };

  validateRestoreDagText = builtins.readFile daguHost.services.dagu.dags.validate-restore-home-assistant;

  inherit (host.virtualisation.oci-containers.containers.home-assistant) volumes;
  mountedReadOnly = target: lib.any (lib.hasSuffix ":${target}:ro") volumes;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    state-dir-stays-writable = lib.elem "/data/home-assistant/config:/config" volumes;
    configuration-is-declared = mountedReadOnly "/config/configuration.yaml";
    packages-are-declared = mountedReadOnly "/config/packages";
    dashboards-are-declared = mountedReadOnly "/config/dashboards";
    dagu-validate-restore-uses-verify-script =
      daguHost.services.dagu.dags ? backup-home-assistant
      && daguHost.services.dagu.dags ? validate-restore-home-assistant
      && daguHost.services.dagu.dags ? restore-home-assistant
      && lib.hasInfix "home-assistant-verify-restore" validateRestoreDagText;
  };

  checks = {
    config =
      pkgs.runCommand "home-assistant-config-test" {
        nativeBuildInputs = [(pkgs.python3.withPackages (p: [p.jinja2 p.pyyaml]))];
      } ''
        PYTHONDONTWRITEBYTECODE=1 python3 ${./check_config.py} ${../config} ${../../lib/climate-units.json} ${../../esphome/devices/epaper-panel.yaml}
        touch $out
      '';

    verify-restore =
      pkgs.runCommand "home-assistant-verify-restore-test" {
        nativeBuildInputs = with pkgs; [
          bash
          coreutils
          gnugrep
          gnutar
        ];
      } ''
        HOME_ASSISTANT_VERIFY_RESTORE_BIN="${lib.getExe homeAssistantVerifyRestore}" \
          bash ${./verify-restore-test.sh}
        touch "$out"
      '';
  };
}
