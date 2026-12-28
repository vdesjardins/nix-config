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
  noExporterCfg = evalHost {
    modules.esphome = {
      enable = true;
      healthExporter.enable = false;
    };
  };
  customCfg = evalHost {
    modules.esphome = {
      enable = true;
      dataDir = "/srv/esphome";
      port = 7000;
      secretsPassagePrefix = "hosts/other/esphome";
      healthExporter.port = 9199;
    };
  };

  container = enabledCfg.virtualisation.oci-containers.containers.esphome;
  customContainer = customCfg.virtualisation.oci-containers.containers.esphome;
  scrapeJobs = cfg: cfg.services.victoriametrics.prometheusConfig.scrape_configs or [];
  hasHealthJob = cfg: lib.any (j: j.job_name == "esphome-health") (scrapeJobs cfg);

  # The module's script with a fake passage, so the test needs no key or network.
  fakePassage = pkgs.writeShellScriptBin "passage" ''
    case "$1" in
      good/common) printf 'wifi_ssid: "test"\nwifi_password: "secret"\n' ;;
      good/device) printf 'dev_api_key: "k"\n' ;;
      dup/device) printf 'wifi_ssid: "other"\n' ;;
      *) exit 1 ;;
    esac
  '';
  syncTest = pkgs.writeShellApplication {
    name = "esphome-sync-test";
    runtimeInputs = [pkgs.coreutils pkgs.jq fakePassage];
    text = ''
      export ESPHOME_SRC="$SRC"
      export ESPHOME_DEST="$DEST"
      export ESPHOME_ENTITY_REFS="''${REFS:-}"
      export ESPHOME_SECRETS_ENTRIES="$ENTRIES"
      ${builtins.readFile ../sync-config.sh}
    '';
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-no-container =
      !(disabledCfg.virtualisation.oci-containers.containers ? esphome)
      && !(disabledCfg.systemd.services ? podman-esphome)
      && !(disabledCfg.systemd.services ? esphome-health-exporter)
      && !(hasHealthJob disabledCfg);
    disabled-leaves-no-tmpfiles = !(lib.any (rule: lib.hasInfix "esphome" rule) disabledCfg.systemd.tmpfiles.rules);

    health-exporter-disable-removes-service-and-job =
      !(noExporterCfg.systemd.services ? esphome-health-exporter)
      && !(hasHealthJob noExporterCfg);

    enabled-defines-loopback-health-exporter =
      enabledCfg.systemd.services ? esphome-health-exporter
      && lib.hasInfix "--listen 127.0.0.1 --port 9119" enabledCfg.systemd.services.esphome-health-exporter.serviceConfig.ExecStart
      && enabledCfg.systemd.services.esphome-health-exporter.serviceConfig.DynamicUser == true
      && hasHealthJob enabledCfg;

    custom-health-exporter-port-is-honoured =
      lib.hasInfix "--port 9199" customCfg.systemd.services.esphome-health-exporter.serviceConfig.ExecStart;

    epaper-panel-exposes-diagnostic-sensors = let
      yaml = builtins.readFile ../devices/epaper-panel.yaml;
    in
      lib.hasInfix "id: data_complete" yaml && lib.hasInfix "id: skipped_redraws" yaml;

    extra-entity-refs-reach-the-exporter =
      lib.hasInfix "--entity-ref climate.masters_ac"
      (evalHost {
        modules.esphome = {
          enable = true;
          healthExporter.extraEntityRefs = ["climate.masters_ac"];
        };
      }).systemd.services.esphome-health-exporter.serviceConfig.ExecStart;

    # The exporter only sees literal ids.
    device-configs-name-entities-literally =
      !(lib.hasInfix "entity_id: !secret" (builtins.readFile ../devices/epaper-panel.yaml));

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
      nativeBuildInputs = [syncTest pkgs.coreutils pkgs.jq];
    } ''
      src=$TMPDIR/src; dest=$TMPDIR/dest
      mkdir -p "$src" "$dest/.esphome/build"
      printf 'esphome:\n    entity_id: sensor.alias_1\n    entity_id: "weather.home" # comment\n    entity_id: sun.sun\n    entity_id: !secret hidden\n' > "$src/device.yaml"
      printf '#pragma once\n' > "$src/state.h"
      chmod 0444 "$src"/*
      echo cached > "$dest/.esphome/build/keep"

      # 1. Installs the configs and merges the entries into secrets.yaml, mode 0600,
      #    and exports non-secret *_entity refs to entity-refs.json, mode 0644.
      refs=$TMPDIR/entity-refs.json
      SRC=$src DEST=$dest REFS=$refs ENTRIES=$'good/common\ngood/device' esphome-sync-test
      test -f "$dest/device.yaml"
      test -f "$dest/state.h"
      grep -q 'wifi_ssid: "test"' "$dest/secrets.yaml"
      grep -q 'dev_api_key: "k"' "$dest/secrets.yaml"
      test "$(stat -c %a "$dest/secrets.yaml")" = 600
      test "$(stat -c %a "$dest/device.yaml")" = 644
      test "$(stat -c %a "$refs")" = 644
      test "$(jq -c . "$refs")" = '["sensor.alias_1","weather.home"]'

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

  checks.health-exporter =
    pkgs.runCommand "esphome-health-exporter-test" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      export PYTHONDONTWRITEBYTECODE=1
      python3 - ${../health_exporter.py} <<'PY'
      import importlib.util
      import json
      import sys
      import tempfile
      from pathlib import Path

      spec = importlib.util.spec_from_file_location("health_exporter", sys.argv[1])
      mod = importlib.util.module_from_spec(spec)
      spec.loader.exec_module(mod)

      with tempfile.TemporaryDirectory() as tmpdir:
          tmp = Path(tmpdir)
          journal = tmp / "journal.jsonl"
          journal.write_text(
              "\n".join([
                  json.dumps({
                      "__REALTIME_TIMESTAMP": "1798140000000000",
                      "MESSAGE": "Device epaper-panel (epaper-panel.yaml): unknown → online (via mdns)",
                  }),
                  json.dumps({
                      "__REALTIME_TIMESTAMP": "1798140060000000",
                      "MESSAGE": "Device epaper-panel (epaper-panel.yaml): online → unknown (via mdns)",
                  }),
                  # Falcon journalctl -o json encodes these colorized messages as byte arrays.
                  json.dumps({
                      "__REALTIME_TIMESTAMP": "1798212604584000",
                      "MESSAGE": list(
                          "\x1b[32m2026-12-25 10:30:04.584 INFO (MainThread) "
                          "[esphome_device_builder.controllers.devices.state_callbacks] "
                          "Device epaper-panel (epaper-panel.yaml): unknown → online (via mdns)\x1b[0m\n"
                          .encode("utf-8")
                      ),
                  }),
                  json.dumps({
                      "__REALTIME_TIMESTAMP": "1798212629454000",
                      "MESSAGE": list(
                          "\x1b[32m2026-12-25 10:30:29.454 INFO (MainThread) "
                          "[esphome_device_builder.controllers.devices.state_callbacks] "
                          "Device epaper-panel (epaper-panel.yaml): online → unknown (via mdns)\x1b[0m\n"
                          .encode("utf-8")
                      ),
                  }),
                  json.dumps({"__REALTIME_TIMESTAMP": "1798212700000000", "MESSAGE": [256]}),
                  json.dumps({"__REALTIME_TIMESTAMP": "1798212700000000", "MESSAGE": [255]}),
                  json.dumps({
                      "__REALTIME_TIMESTAMP": "1798141000000000",
                      "MESSAGE": "Device epaper-panel (epaper-panel.yaml): unknown -> online (via mdns)",
                  }),
              ]) + "\n",
              encoding="utf-8",
          )

          refs = tmp / "entity-refs.json"
          refs.write_text(
              json.dumps([
                  "weather.forecast_home",
                  "climate.masters_ac",
                  "climate.c0393756ac71",
                  "climate.disabled_ac",
              ]),
              encoding="utf-8",
          )

          registry = tmp / "core.entity_registry"
          registry.write_text(
              json.dumps({
                  "data": {
                      "entities": [
                          {"entity_id": "weather.forecast_home", "disabled_by": None},
                          {"entity_id": "climate.masters_ac", "disabled_by": None},
                          {"entity_id": "climate.disabled_ac", "disabled_by": "user"},
                      ]
                  }
              }),
              encoding="utf-8",
          )

          out = mod.render_metrics(
              devices=["epaper-panel", "missing-panel"],
              journal_unit="podman-esphome.service",
              lookback_seconds=86400,
              journal_file=journal,
              entity_refs_path=refs,
              ha_registry_path=registry,
              extra_refs=["climate.renamed_ac", "climate.masters_ac"],
          )

          assert 'esphome_device_last_seen_timestamp_seconds{device="epaper-panel"} 1798212604.584' in out, out
          assert 'esphome_device_seen_recently{device="epaper-panel"} 1' in out, out
          assert 'esphome_device_last_seen_timestamp_seconds{device="missing-panel"} 0.000' in out, out
          assert 'esphome_device_seen_recently{device="missing-panel"} 0' in out, out
          assert 'esphome_ha_registry_readable 1' in out, out
          assert 'esphome_ha_entity_present{entity_id="weather.forecast_home"} 1' in out, out
          assert 'esphome_ha_entity_present{entity_id="climate.masters_ac"} 1' in out, out
          assert 'esphome_ha_entity_present{entity_id="climate.c0393756ac71"} 0' in out, out
          assert 'esphome_ha_entity_present{entity_id="climate.disabled_ac"} 0' in out, out

          assert 'esphome_ha_entity_present{entity_id="climate.renamed_ac"} 0' in out, out
          assert out.count('entity_id="climate.masters_ac"') == 1, out

          # Missing registry fails closed cleanly without emitting false positives.
          out_missing = mod.render_metrics(
              devices=["epaper-panel"],
              journal_unit="podman-esphome.service",
              lookback_seconds=86400,
              journal_file=journal,
              entity_refs_path=refs,
              ha_registry_path=tmp / "nope.json",
          )
          assert 'esphome_ha_registry_readable 0' in out_missing, out_missing
          assert 'esphome_ha_entity_present' not in out_missing, out_missing

      print("OK")
      PY
      touch $out
    '';
}
