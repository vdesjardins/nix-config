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

  disabledCfg = evalHost {modules.externalHeartbeat.enable = false;};
  enabledCfg = evalHost {
    modules.externalHeartbeat = {
      enable = true;
      hostPassageEntry = "hosts/test/external-heartbeat/host-url";
    };
  };
  grafanaCfg = evalHost {
    modules.externalHeartbeat = {
      enable = true;
      grafana.passageEntry = "hosts/test/external-heartbeat/grafana-url";
    };
  };

  stubCurl = pkgs.writeShellScriptBin "curl" ''
    last="''${*: -1}"
    printf '%s\n' "$last" >> "$TEST_LOG"
    case "$last" in
      */metrics) cat "$TEST_METRICS" ;;
    esac
  '';
  heartbeatTest = pkgs.writeShellApplication {
    name = "external-heartbeat-test";
    runtimeInputs = [stubCurl pkgs.coreutils pkgs.gawk];
    text = builtins.readFile ../external-heartbeat.sh;
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-has-no-timer = !(disabledCfg.systemd.timers ? external-heartbeat);
    disabled-has-no-service = !(disabledCfg.systemd.services ? external-heartbeat);
    disabled-has-no-secret-script = !(disabledCfg.system.activationScripts ? external-heartbeat-secrets);

    enabled-has-timer = enabledCfg.systemd.timers ? external-heartbeat;
    enabled-timer-wanted-by-timers-target =
      builtins.elem "timers.target" enabledCfg.systemd.timers.external-heartbeat.wantedBy;
    enabled-provisions-passage-secret =
      lib.hasInfix "hosts/test/external-heartbeat/host-url" enabledCfg.system.activationScripts.external-heartbeat-secrets.text;
    host-only-skips-grafana-metrics =
      enabledCfg.systemd.services.external-heartbeat.environment.EH_METRICS_URL == "";
    grafana-check-uses-metrics-url =
      grafanaCfg.systemd.services.external-heartbeat.environment.EH_METRICS_URL == "http://127.0.0.1:3000/metrics";
    enabled-needs-an-entry =
      (builtins.tryEval (evalHost {modules.externalHeartbeat.enable = true;}).system.build.toplevel.drvPath).success == false;
  };

  checks.external-heartbeat-runtime = pkgs.runCommand "test-external-heartbeat" {} ''
    set -euo pipefail
    work="$(mktemp -d)"
    export TEST_LOG="$work/log" TEST_METRICS="$work/metrics" EH_STATE_DIR="$work"
    export EH_METRICS_URL=http://grafana.test/metrics
    export HEARTBEAT_HOST_URL=https://hc.test/ping/host/
    export HEARTBEAT_GRAFANA_URL=https://hc.test/ping/grafana
    run() { : > "$TEST_LOG"; ${lib.getExe heartbeatTest} 2>"$work/err"; }

    printf 'grafana_alerting_rule_evaluations_total{org="1"} 10\n' > "$TEST_METRICS"
    run
    grep -qx 'https://hc.test/ping/host' "$TEST_LOG"
    grep -qx 'https://hc.test/ping/grafana' "$TEST_LOG"

    # Stalled evaluation counter: host still pinged, Grafana check withheld.
    run
    grep -qx 'https://hc.test/ping/host' "$TEST_LOG"
    ! grep -q 'ping/grafana' "$TEST_LOG"
    grep -q stalled "$work/err"

    # Counter advances again: recovery ping resumes.
    printf 'grafana_alerting_rule_evaluations_total{org="1"} 12\n' > "$TEST_METRICS"
    run
    grep -qx 'https://hc.test/ping/grafana' "$TEST_LOG"

    # Grafana restarted: counter reset below the stored value still counts.
    printf 'grafana_alerting_rule_evaluations_total{org="1"} 2\n' > "$TEST_METRICS"
    run
    grep -qx 'https://hc.test/ping/grafana' "$TEST_LOG"

    # No metrics (Grafana down): never pings the Grafana check.
    : > "$TEST_METRICS"
    run
    ! grep -q 'ping/grafana' "$TEST_LOG"

    # Grafana up but no evaluation series (no rules provisioned): no ping.
    rm -f "$work/grafana-evaluations"
    printf 'grafana_alerting_rule_status_sync_duration_seconds_count 0\n' > "$TEST_METRICS"
    run
    ! grep -q 'ping/grafana' "$TEST_LOG"

    # Empty URLs disable the corresponding check.
    HEARTBEAT_HOST_URL= HEARTBEAT_GRAFANA_URL= run
    ! test -s "$TEST_LOG"
    touch $out
  '';
}
