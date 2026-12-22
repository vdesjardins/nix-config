{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extra:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../default.nix
        ({
            system.stateVersion = "24.11";
            networking.hostName = "falcon";
            time.timeZone = "UTC";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
          }
          // extra)
      ];
    }).config;

  disabledCfg = evalHost {modules.esphome.enable = false;};
  enabledCfg = evalHost {modules.esphome.enable = true;};
  customCfg = evalHost {
    modules.esphome = {
      enable = true;
      dataDir = "/srv/esphome";
      port = 7000;
      secretsPassagePrefix = "hosts/other/esphome";
    };
  };

  container = enabledCfg.virtualisation.oci-containers.containers.esphome;
  customContainer = customCfg.virtualisation.oci-containers.containers.esphome;

  # The module's script with a fake passage, so the test needs no key or network.
  fakePassage = pkgs.writeShellScriptBin "passage" ''
    case "$1" in
      good/common) printf 'wifi_ssid: "test"\n' ;;
      good/device) printf 'dev_api_key: "k"\n' ;;
      dup/device) printf 'wifi_ssid: "other"\n' ;;
      *) exit 1 ;;
    esac
  '';
  syncTest = pkgs.writeShellApplication {
    name = "esphome-sync-test";
    runtimeInputs = [pkgs.coreutils fakePassage];
    text = ''
      export ESPHOME_SRC="$SRC"
      export ESPHOME_DEST="$DEST"
      export ESPHOME_SECRETS_ENTRIES="$ENTRIES"
      ${builtins.readFile ../sync-config.sh}
    '';
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-no-container =
      !(disabledCfg.virtualisation.oci-containers.containers ? esphome)
      && !(disabledCfg.systemd.services ? podman-esphome);
    disabled-leaves-no-tmpfiles = !(lib.any (rule: lib.hasInfix "esphome" rule) disabledCfg.systemd.tmpfiles.rules);

    enabled-defines-container = enabledCfg.virtualisation.oci-containers.containers ? esphome;
    enabled-pins-image-tag = lib.hasPrefix "ghcr.io/esphome/esphome:20" container.image;
    enabled-dashboard-listens-on-loopback-only =
      lib.take 7 container.cmd
      == ["dashboard" "--host" "127.0.0.1" "--port" "6052" "--remote-build-host" "127.0.0.1"]
      && lib.last container.cmd == "/config";
    enabled-uses-host-network = container.extraOptions == ["--network=host"];
    enabled-mounts-config-and-cache =
      container.volumes
      == [
        "/data/esphome/config:/config"
        "/data/esphome/cache:/cache"
      ];
    enabled-syncs-config-before-start =
      lib.any (lib.hasInfix "esphome-sync-config")
      enabledCfg.systemd.services.podman-esphome.serviceConfig.ExecStartPre;
    enabled-reads-shared-and-per-device-secrets =
      enabledCfg.modules.esphome.secretsPassageEntries
      == [
        "hosts/falcon/esphome/common"
        "hosts/falcon/esphome/devices/epaper-panel"
      ];
    secrets-prefix-is-honoured =
      customCfg.modules.esphome.secretsPassageEntries
      == [
        "hosts/other/esphome/common"
        "hosts/other/esphome/devices/epaper-panel"
      ];

    options-are-honoured =
      customContainer.volumes
      == [
        "/srv/esphome/config:/config"
        "/srv/esphome/cache:/cache"
      ]
      && lib.elem "7000" customContainer.cmd;
  };

  checks.sync-config =
    pkgs.runCommand "esphome-sync-config-test" {
      nativeBuildInputs = [syncTest pkgs.coreutils];
    } ''
      src=$TMPDIR/src; dest=$TMPDIR/dest
      mkdir -p "$src" "$dest/.esphome/build"
      printf 'esphome:\n' > "$src/device.yaml"
      printf '#pragma once\n' > "$src/state.h"
      chmod 0444 "$src"/*
      echo cached > "$dest/.esphome/build/keep"

      # 1. Installs the configs and merges the entries into secrets.yaml, mode 0600.
      SRC=$src DEST=$dest ENTRIES=$'good/common\ngood/device' esphome-sync-test
      test -f "$dest/device.yaml"
      test -f "$dest/state.h"
      grep -q 'wifi_ssid: "test"' "$dest/secrets.yaml"
      grep -q 'dev_api_key: "k"' "$dest/secrets.yaml"
      test "$(stat -c %a "$dest/secrets.yaml")" = 600
      test "$(stat -c %a "$dest/device.yaml")" = 644

      # 2. Never touches build output.
      test "$(cat "$dest/.esphome/build/keep")" = cached

      # 3. One unreadable entry keeps the previous file whole and still succeeds.
      SRC=$src DEST=$dest ENTRIES=$'good/common\nbad/device' esphome-sync-test 2> "$TMPDIR/err"
      grep -q 'could not read passage entry bad/device' "$TMPDIR/err"
      grep -q 'keeping existing secrets.yaml' "$TMPDIR/err"
      grep -q 'dev_api_key: "k"' "$dest/secrets.yaml"

      # 4. The same key in two entries is refused.
      SRC=$src DEST=$dest ENTRIES=$'good/common\ndup/device' esphome-sync-test 2> "$TMPDIR/err"
      grep -q 'duplicate secret keys across entries: wifi_ssid' "$TMPDIR/err"
      grep -q 'wifi_ssid: "test"' "$dest/secrets.yaml"
      ! grep -q '"other"' "$dest/secrets.yaml"

      # 5. Leaves no temporary files behind.
      test -z "$(find "$dest" -maxdepth 1 -name '.secrets.*')"

      # 6. Without a previous secrets file, a failure creates none.
      rm "$dest/secrets.yaml"
      SRC=$src DEST=$dest ENTRIES=bad/device esphome-sync-test 2>/dev/null
      test ! -e "$dest/secrets.yaml"
      touch $out
    '';
}
