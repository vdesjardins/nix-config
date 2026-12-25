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
            networking.hostName = "test-host";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
          }
          // extra)
      ];
    }).config;

  disabledCfg = evalHost {modules.otelRelay.enable = false;};
  enabledCfg = evalHost {modules.otelRelay.enable = true;};
  alloyConfigText = builtins.readFile ../config/config.alloy;
  svcCfg = enabledCfg.systemd.services.alloy.serviceConfig;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-alloy-off = !disabledCfg.services.alloy.enable;
    disabled-defines-no-alloy-service = !(disabledCfg.systemd.services ? alloy);

    enabled-turns-on-alloy = enabledCfg.services.alloy.enable;
    enabled-passes-public-preview-and-listen-flags =
      builtins.elem "--stability.level=public-preview" enabledCfg.services.alloy.checkConfigFlags
      && builtins.elem "--stability.level=public-preview" enabledCfg.services.alloy.extraFlags
      && builtins.elem "--disable-reporting" enabledCfg.services.alloy.extraFlags
      && builtins.elem "--server.http.listen-addr=127.0.0.1:12346" enabledCfg.services.alloy.extraFlags;

    enabled-bounds-systemd-memory-logs-and-stop-timeout =
      svcCfg.MemoryHigh
      == "384M"
      && svcCfg.MemoryMax == "512M"
      && svcCfg.LogRateLimitIntervalSec == "60s"
      && svcCfg.LogRateLimitBurst == 20
      && svcCfg.TimeoutStopSec == "30s";

    traces-use-tailnet-only-name =
      lib.hasInfix ''endpoint = "http://falcon.cerberus-pollux.ts.net:10428/insert/opentelemetry"'' alloyConfigText;

    config-includes-memory-limiter-and-persistent-queues =
      lib.hasInfix ''otelcol.processor.memory_limiter "relay"'' alloyConfigText
      && lib.hasInfix ''directory        = "/var/lib/alloy/queue/metrics"'' alloyConfigText
      && lib.hasInfix ''directory        = "/var/lib/alloy/queue/traces"'' alloyConfigText
      && lib.hasInfix ''directory        = "/var/lib/alloy/queue/logs"'' alloyConfigText
      && lib.hasInfix ''queue_size    = 256'' alloyConfigText
      && lib.hasInfix ''max_elapsed_time = "10m"'' alloyConfigText;
  };

  checks = {
    config-valid = pkgs.runCommand "test-otel-relay-config-valid" {} ''
      ${pkgs.grafana-alloy}/bin/alloy validate \
        --stability.level=public-preview \
        ${../config/config.alloy}
      touch "$out"
    '';

    outage-recovery = pkgs.runCommand "test-otel-relay-outage-recovery" {} ''
      ${pkgs.python3}/bin/python3 ${./outage_recovery_test.py} \
        ${pkgs.grafana-alloy}/bin/alloy \
        ${../config/config.alloy}
      touch "$out"
    '';
  };
}
