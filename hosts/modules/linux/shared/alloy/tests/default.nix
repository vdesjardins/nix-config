{
  flake,
  pkgs,
  system,
  ...
}: let
  cfg =
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = {inputs = flake.inputs // {self = flake;};};
      modules = [
        ../default.nix
        {
          system.stateVersion = "24.11";
          networking.hostName = "falcon";
          fileSystems."/" = {
            device = "/dev/null";
            fsType = "ext4";
          };
          boot.loader.grub.enable = false;
        }
      ];
    }).config;

  configText = builtins.readFile ../config/config.alloy;
  omadaBlock = builtins.elemAt (builtins.split "loki.source.syslog \"receiver_omada\"" configText) 2;
  omadaListeners = builtins.elemAt (builtins.split "loki.relabel \"syslog\"" omadaBlock) 0;
in {
  assertions = {
    experimental-stability-enabled = builtins.elem "--stability.level=experimental" cfg.services.alloy.extraFlags;
    omada-listeners-use-raw = builtins.length (builtins.split "syslog_format = \"raw\"" omadaListeners) == 5;
    omada-listeners-not-strict-rfc = builtins.match ".*rfc(3164|5424).*" (builtins.replaceStrings ["\n"] [" "] omadaListeners) == null;
  };

  checks.omada-udp-ingest =
    pkgs.runCommand "alloy-omada-udp-ingest" {
      nativeBuildInputs = [pkgs.grafana-alloy pkgs.curl pkgs.bash pkgs.coreutils];
    } ''
      alloy run --stability.level=experimental --disable-reporting \
        --storage.path=$TMPDIR/data --server.http.listen-addr=127.0.0.1:12399 \
        ${../config} > alloy.log 2>&1 &
      pid=$!
      trap 'kill $pid 2>/dev/null || true' EXIT
      for _ in $(seq 1 30); do
        curl -sf 127.0.0.1:12399/-/ready >/dev/null && break
        sleep 1
      done
      # Shape observed from the Omada controller on falcon (nix-mm6.16).
      printf '%s' '<142>1 2026-12-22 17:43:05 home-Default - - - [ap:ap-west:24-2F-D0-7B-D7-B4] WAN2 link up' \
        > /dev/udp/127.0.0.1/10516
      sleep 3
      metrics=$(curl -sf 127.0.0.1:12399/metrics)
      echo "$metrics" | grep -E '^loki_source_syslog_entries_total' | grep -v ' 0$' \
        || { echo "no syslog entry ingested"; cat alloy.log; exit 1; }
      if echo "$metrics" | grep -E '^loki_source_syslog_parsing_errors_total' | grep -v ' 0$'; then
        echo "syslog parse errors"; cat alloy.log; exit 1
      fi
      touch $out
    '';
}
